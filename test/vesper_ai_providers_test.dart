import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/services/vesper_ai/ai_provider.dart';
import 'package:nox_iptv/services/vesper_ai/gemini_provider.dart';
import 'package:nox_iptv/services/vesper_ai/openai_provider.dart';
import 'package:nox_iptv/services/vesper_ai/vesper_ai.dart';
import 'package:nox_iptv/services/vesper_ai/vesper_commands.dart';
import 'package:nox_iptv/services/vesper_ai/vesper_tools.dart';

final _tools = vesperTools.where((t) => t.name == 'search').toList();

void main() {
  test('OpenAI-compatible: tool calls and tool messages', () async {
    final bodies = <Map<String, dynamic>>[];
    var round = 0;
    final ai = OpenAiProvider(
        apiKey: '',
        model: 'llama3',
        baseUrl: 'http://192.168.1.5:11434/v1/',
        client: MockClient((req) async {
          expect(req.url.toString(),
              'http://192.168.1.5:11434/v1/chat/completions');
          expect(req.headers.containsKey('authorization'), isFalse);
          bodies.add(jsonDecode(req.body) as Map<String, dynamic>);
          round++;
          return http.Response(
              jsonEncode({
                'choices': [
                  {
                    'message': round == 1
                        ? {
                            'role': 'assistant',
                            'content': null,
                            'tool_calls': [
                              {
                                'id': 'c1',
                                'type': 'function',
                                'function': {
                                  'name': 'search',
                                  'arguments': '{"query":"dune"}'
                                }
                              }
                            ]
                          }
                        : {'role': 'assistant', 'content': 'Found Dune.'}
                  }
                ]
              }),
              200);
        }));
    final words = await ai.send('dune',
        system: 's',
        tools: _tools,
        runTool: (name, args) async => {'q': args['query']});
    expect(words, 'Found Dune.');
    final msgs = bodies[1]['messages'] as List;
    expect(msgs.first['role'], 'system');
    expect(msgs.last['role'], 'tool');
    expect(msgs.last['tool_call_id'], 'c1');
    expect(
        bodies.first['tools'][0]['function']['parameters']['type'], 'object');
  });

  test('Gemini: function calls, upper-case schema, model turn kept', () async {
    final bodies = <Map<String, dynamic>>[];
    var round = 0;
    final ai = GeminiProvider(
        apiKey: 'g',
        model: 'gemini-2.5-flash',
        client: MockClient((req) async {
          expect(req.headers['x-goog-api-key'], 'g');
          bodies.add(jsonDecode(req.body) as Map<String, dynamic>);
          round++;
          return http.Response(
              jsonEncode({
                'candidates': [
                  {
                    'content': {
                      'role': 'model',
                      'parts': round == 1
                          ? [
                              {
                                'functionCall': {
                                  'name': 'search',
                                  'args': {'query': 'tsn'}
                                },
                                'thoughtSignature': 'abc'
                              }
                            ]
                          : [
                              {'text': 'Done, playing.'}
                            ]
                    }
                  }
                ]
              }),
              200);
        }));
    final words = await ai.send('tsn',
        system: 's', tools: _tools, runTool: (_, __) async => {'ok': true});
    expect(words, 'Done, playing.');
    final decl = bodies.first['tools'][0]['functionDeclarations'][0];
    expect(decl['parameters']['type'], 'OBJECT');
    expect(decl['parameters']['properties']['query']['type'], 'STRING');
    final contents = bodies[1]['contents'] as List;
    expect(contents[1]['parts'][0]['thoughtSignature'], 'abc');
    expect(contents[2]['parts'][0]['functionResponse']['name'], 'search');
  });

  test('Gemini: every list in every Vesper tool says what it holds', () {
    // Gemini refuses the whole request when one ARRAY has no `items`
    // (Discord 2026-12-03: HTTP 400 "...function_declarations[8].parameters
    // .properties[refs].items: missing field" on every question).
    final missing = <String>[];
    void walk(Object? node, String path) {
      if (node is! Map) return;
      if (node['type'] == 'ARRAY') {
        final items = node['items'];
        if (items is! Map || items['type'] is! String) missing.add(path);
      }
      final props = node['properties'];
      if (props is Map) {
        for (final e in props.entries) {
          walk(e.value, '$path.${e.key}');
        }
      }
      walk(node['items'], '$path[]');
    }

    var lists = 0;
    for (final t in vesperTools) {
      final converted = GeminiProvider.schema(t.schema);
      walk(converted, t.name);
      lists += RegExp('"ARRAY"').allMatches(jsonEncode(converted)).length;
    }
    expect(lists, greaterThan(0), reason: 'the tools have list settings');
    expect(missing, isEmpty);

    // Nested lists keep their own item type too.
    final nested = GeminiProvider.schema({
      'type': 'object',
      'properties': {
        'rows': {
          'type': 'array',
          'items': {
            'type': 'object',
            'properties': {
              'ids': {
                'type': 'array',
                'items': {'type': 'string'}
              }
            }
          }
        }
      }
    });
    expect(nested['properties'], {
      'rows': {
        'type': 'ARRAY',
        'items': {
          'type': 'OBJECT',
          'properties': {
            'ids': {
              'type': 'ARRAY',
              'items': {'type': 'STRING'}
            }
          }
        }
      }
    });
  });

  test('provider settings: what is needed for each', () {
    AiProvider? make(String? p,
            {String model = '', String key = '', String url = ''}) =>
        AiProvider.fromSettings(
            provider: p, model: model, apiKey: key, baseUrl: url);
    expect(make(null, key: 'x'), isNull);
    expect(make('openai', key: 'k'), isNull, reason: 'model needed');
    expect(make('openai', model: 'm'), isNull, reason: 'OpenAI needs a key');
    expect(
        make('openai', model: 'm', url: 'http://10.0.0.2:1234/v1'), isNotNull);
    expect(make('gemini', key: 'k'), isA<GeminiProvider>());
  });

  test('built-in results read as short sentences', () {
    VesperReply r(String tool, Map<String, Object?> args,
            Map<String, Object?> result) =>
        VesperAi.describeResult(VesperCommand(tool, args), result);
    expect(
        r('play', {'name': 'tsn'}, {'playing': 'TSN 1'}).text, 'Playing TSN 1');
    expect(r('play', {'name': 'tsn'}, {'playing': 'TSN 1'}).acted, isTrue);
    expect(r('play', {'name': 'zzz'}, {'error': 'x'}).text,
        'I could not find "zzz" in your playlists.');
    expect(r('player', {'action': 'pause'}, {'done': 'paused'}).text, 'Paused');
    expect(
        r('player', {'action': 'seek'},
            {'error': 'This live channel cannot be rewound.'}).text,
        'This channel cannot be rewound.');
    expect(r('player', {'action': 'next_episode'}, {'playing': 'S01E02'}).text,
        'Playing S01E02');
    expect(
        r('player', {
          'action': 'next_episode'
        }, {
          'error': 'No next episode: this is the last one, or not a show.'
        }).text,
        'No next episode.');
    expect(
        r('player', {
          'action': 'previous_episode'
        }, {
          'error': 'No previous episode: this is the first one, or not a show.'
        }).text,
        'No previous episode.');
    expect(
        r('now_playing', const {}, {
          'title': 'TSN 1',
          'on_now': {'title': 'SportsCentre'},
          'next': {'title': 'NHL', 'start': '19:00'},
        }).text,
        'TSN 1 · now: SportsCentre · next: NHL at 19:00');
    expect(r('now_playing', const {}, {'playing': null}).text,
        'Nothing is playing.');
  });

  test('every tool schema is an object with known types', () {
    const allowed = {
      'string',
      'integer',
      'boolean',
      'number',
      'array',
      'object'
    };
    for (final t in vesperTools) {
      expect(t.schema['type'], 'object', reason: t.name);
      final props = (t.schema['properties'] as Map?) ?? const {};
      for (final e in props.entries) {
        expect(allowed, contains((e.value as Map)['type']),
            reason: '${t.name}.${e.key}');
      }
      for (final r in (t.schema['required'] as List?) ?? const []) {
        expect(props.containsKey(r), isTrue, reason: '${t.name} requires $r');
      }
      expect(RegExp(r'^[a-z_]{1,64}$').hasMatch(t.name), isTrue);
    }
    expect(
        vesperTools.map((t) => t.name).toSet(), hasLength(vesperTools.length));
  });

  test('rankByName: exact (provider tag ignored), whole words, then shorter',
      () {
    final names = ['TSN 1 HD', 'CA: TSN 1', 'TSN 1', 'TSN 10', 'RDS'];
    // "TSN 10" is a different channel: last (2026-11-06 voice report).
    expect(rankByName(names, 'tsn 1', (s) => s),
        ['TSN 1', 'CA: TSN 1', 'TSN 1 HD', 'TSN 10']);
    expect(rankByName(names, '', (s) => s), isEmpty);
  });
}
