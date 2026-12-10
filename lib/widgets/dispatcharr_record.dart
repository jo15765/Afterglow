import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../l10n/l10n.dart';
import '../models/channel.dart';
import '../models/epg_program.dart';
import '../services/dispatcharr.dart';
import '../utils/time_format.dart';
import 'glass_menu.dart';
import 'tv_dialog_option.dart';

/// "Record on the server" for a channel of the viewer's Dispatcharr: the
/// server records [show] (its DVR, even with this device off). Returns what
/// to tell the viewer.
Future<String> recordOnDispatcharr(Channel channel, EpgProgram show) async {
  try {
    await DispatcharrDvr.instance.recordOnce(channel,
        title: show.title,
        start: show.start,
        end: show.stop,
        description: show.description);
    return tr('The server records {title}.', {'title': show.title});
  } catch (e) {
    return dispatcharrRecordingErrorText(e);
  }
}

/// "Record every episode on the server": every airing of [show]'s title on
/// [channel], or only the ones the server's guide marks new (asked first).
/// Returns what to tell the viewer, null when they backed out.
Future<String?> recordSeriesOnDispatcharr(
    BuildContext context, Channel channel, EpgProgram show) async {
  final newOnly = await showDispatcharrSeriesChoice(context,
      title: show.title, channelName: channel.name);
  if (newOnly == null) return null;
  return recordSeriesOnDispatcharrAs(channel, show, newOnly: newOnly);
}

/// [recordSeriesOnDispatcharr] once the viewer chose ([newOnly]).
Future<String> recordSeriesOnDispatcharrAs(Channel channel, EpgProgram show,
    {required bool newOnly}) async {
  try {
    await DispatcharrDvr.instance
        .recordSeries(channel, title: show.title, newOnly: newOnly);
    return newOnly
        ? tr('The server records the new episodes of {title}.',
            {'title': show.title})
        : tr('The server records every episode of {title}.',
            {'title': show.title});
  } catch (e) {
    return dispatcharrRecordingErrorText(e);
  }
}

/// "Record weekly on the server": [show]'s time every week until a day the
/// viewer picks (1, 3 or 6 months; Dispatcharr's weekly rules need an
/// end). Returns what to tell the viewer, null when they backed out.
Future<String?> recordWeeklyOnDispatcharr(
    BuildContext context, Channel channel, EpgProgram show) async {
  final months = await showDispatcharrWeeklyChoice(context, channel, show);
  if (months == null) return null;
  return recordWeeklyOnDispatcharrAs(channel, show, months: months);
}

/// [recordWeeklyOnDispatcharr] once the viewer chose how long.
Future<String> recordWeeklyOnDispatcharrAs(Channel channel, EpgProgram show,
    {required int months}) async {
  try {
    final plan = await DispatcharrDvr.instance.recordWeekly(channel,
        title: show.title, start: show.start, end: show.stop, months: months);
    final local = show.start.toLocal();
    return tr(
        'The server records {title} every {day} at {time} until {date}.', {
      'title': show.title,
      'day': DateFormat('EEEE').format(local),
      'time': TimeFormat.hm.format(local),
      'date': dispatcharrEndDate(plan.endDate),
    });
  } catch (e) {
    return dispatcharrRecordingErrorText(e);
  }
}

/// A weekly rule's last day, in the viewer's language (`Intl
/// .defaultLocale`, set with the app's language).
String dispatcharrEndDate(DateTime day) =>
    DateFormat.yMMMd().format(DateTime(day.year, day.month, day.day));

/// How long to record [show] every week: 1, 3 (first) or 6 months, each
/// with its last day (earlier when the server's clock changes for summer
/// time on another date than this device's). Null = backed out.
Future<int?> showDispatcharrWeeklyChoice(
    BuildContext context, Channel channel, EpgProgram show) {
  final local = show.start.toLocal();
  Widget twoLines(String title, String detail) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title),
          const SizedBox(height: 2),
          Text(detail,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.normal,
                  color: Colors.white60)),
        ],
      );
  final options = [
    for (final (months, label) in [
      (1, tr('For 1 month')),
      (3, tr('For 3 months')),
      (6, tr('For 6 months')),
    ])
      if (DispatcharrDvr.instance.weeklyPlanNow(channel,
              start: show.start, end: show.stop, months: months)
          case final plan?)
        (months: months, label: label, plan: plan),
  ];
  return showGlassMenu<int>(
    context: context,
    builder: (context) => GlassMenuDialog(
      maxWidth: 420,
      title: Text(tr('Record weekly on the server'),
          maxLines: 1, overflow: TextOverflow.ellipsis),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(
              tr('{title} · every {day} at {time}', {
                'title': show.title,
                'day': DateFormat('EEEE').format(local),
                'time': TimeFormat.hm.format(local),
              }),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, color: Colors.white60)),
        ),
        for (final o in options)
          TvDialogOption(
            key: ValueKey('dispatcharr-weekly-${o.months}'),
            autofocus: o.months == 3 ||
                (o.months == options.last.months &&
                    !options.any((x) => x.months == 3)),
            onPressed: () => Navigator.of(context).pop(o.months),
            child: twoLines(
                o.label,
                tr('Until {date}',
                    {'date': dispatcharrEndDate(o.plan.endDate)})),
          ),
        TvDialogOption(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Cancel')),
        ),
      ],
    ),
  );
}

/// The line Record on the server's place shows to an account that may
/// only watch Dispatcharr's recordings (not an action: the remote passes
/// it by).
class DispatcharrNeedsManage extends StatelessWidget {
  const DispatcharrNeedsManage({super.key});

  @override
  Widget build(BuildContext context) => Padding(
        key: const ValueKey('dispatcharr-needs-manage'),
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.info_outline, size: 18, color: Colors.white54),
            const SizedBox(width: 10),
            Expanded(
              child: Text(dispatcharrNeedsManageText(),
                  style: const TextStyle(fontSize: 13, color: Colors.white60)),
            ),
          ],
        ),
      );
}

/// Every airing (false) or new episodes only (true); null = backed out.
/// Dispatcharr's own guide asks the same ("Every episode" / "New episodes
/// only").
Future<bool?> showDispatcharrSeriesChoice(BuildContext context,
    {required String title, required String channelName}) {
  Widget twoLines(String title, String detail) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title),
          const SizedBox(height: 2),
          Text(detail,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.normal,
                  color: Colors.white60)),
        ],
      );
  return showGlassMenu<bool>(
    context: context,
    builder: (context) => GlassMenuDialog(
      maxWidth: 420,
      title: Text(tr('Record series'),
          maxLines: 1, overflow: TextOverflow.ellipsis),
      children: [
        TvDialogOption(
          key: const ValueKey('dispatcharr-series-every'),
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(false),
          child: twoLines(
              tr('Every airing'),
              tr('Every showing of {title} on {channel}',
                  {'title': title, 'channel': channelName})),
        ),
        TvDialogOption(
          key: const ValueKey('dispatcharr-series-new'),
          onPressed: () => Navigator.of(context).pop(true),
          child: twoLines(tr('New episodes only'),
              tr('Only the ones the guide marks as new')),
        ),
        TvDialogOption(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Cancel')),
        ),
      ],
    ),
  );
}
