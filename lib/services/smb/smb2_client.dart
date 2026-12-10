// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'ntlm.dart';

/// A small SMB2 client in Dart for the network folder on Apple TV and
/// iPhone (Android uses smbj in NetworkFolder.kt, Windows its own share
/// support): sign in (NTLMv2, guest, anonymous), open a share, list a
/// folder, read any byte range of a file, delete a file, free space.
///
/// Dialects 2.0.2 and 2.1: every Windows since Vista, Samba and NAS take
/// them. Messages are signed (HMAC-SHA256) when the server asks for it.
/// SMB 3 (encryption) is not spoken: a server that only takes SMB 3 says
/// so at Negotiate ([SmbException.notSupported]).
///
/// Requests run side by side on one connection (each answer finds its
/// request by message id), within the credits the server grants.
class Smb2Client {
  Smb2Client._(this._socket, this.host);

  final Socket _socket;
  final String host;

  static const _negotiate = 0, _sessionSetup = 1, _logoff = 2;
  static const _treeConnect = 3, _treeDisconnect = 4, _create = 5;
  static const _close = 6, _read = 8, _queryDirectory = 14, _queryInfo = 16;

  static const statusOk = 0;
  static const statusPending = 0x00000103;
  static const statusMoreProcessing = 0xC0000016;
  static const statusNoMoreFiles = 0x80000006;
  static const statusEndOfFile = 0xC0000011;
  static const statusBufferOverflow = 0x80000005;

  /// How long one request may wait for its answer.
  static const requestTimeout = Duration(seconds: 30);

  int _messageId = 0;
  int _credits = 1;
  int _sessionId = 0;
  Uint8List? _signingKey;
  bool _signRequired = false;
  int dialect = 0;
  bool _largeMtu = false;
  int _maxRead = 65536;
  bool _closed = false;

  final _pending = <int, Completer<_Reply>>{};
  final _creditWaiters = <Completer<void>>[];
  final _chunks = <Uint8List>[];
  int _buffered = 0;
  int _need = -1;
  StreamSubscription<Uint8List>? _sub;

  /// The share opened by [connect] ([treeConnect]).
  int _treeId = 0;

  bool get isClosed => _closed;

  /// Biggest read this connection asks for in one request.
  int get readChunk => _largeMtu ? min(_maxRead, 1024 * 1024) : 65536;

  /// Connects to [host] (port 445), signs in and opens [share].
  /// [user] empty = guest, then anonymous.
  static Future<Smb2Client> connect({
    required String host,
    required String share,
    String user = '',
    String password = '',
    String domain = '',
    int port = 445,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final socket = await Socket.connect(host, port, timeout: timeout);
    socket.setOption(SocketOption.tcpNoDelay, true);
    final c = Smb2Client._(socket, host);
    c._listen();
    try {
      await c._negotiateDialect();
      final parsed = _splitUser(user, domain);
      if (parsed.user.isEmpty) {
        // A share open to everyone: guest first, then anonymous (some NAS
        // take only one of them; NetworkFolder.kt does the same).
        try {
          await c._login('Guest', '', '');
        } on SmbException {
          c._sessionId = 0;
          await c._login('', '', '');
        }
      } else {
        await c._login(parsed.user, password, parsed.domain);
      }
      await c._connectTree(share);
      return c;
    } catch (_) {
      await c.close();
      rethrow;
    }
  }

  /// `DOMAIN\user` or `user@domain` typed in the user field.
  static ({String user, String domain}) _splitUser(String user, String domain) {
    final u = user.trim();
    final slash = u.indexOf('\\');
    if (slash > 0) {
      return (user: u.substring(slash + 1), domain: u.substring(0, slash));
    }
    final at = u.indexOf('@');
    if (at > 0 && domain.isEmpty) {
      return (user: u.substring(0, at), domain: u.substring(at + 1));
    }
    return (user: u, domain: domain.trim());
  }

  void _listen() {
    _sub = _socket.listen(_onData,
        onError: (Object e) => _fail(e), onDone: () => _fail(null));
  }

  /// Socket data waits in [_chunks] until a whole message is in: a 1 MB
  /// read arrives in many pieces, and joining them on every piece copied
  /// the same bytes again and again.
  void _onData(Uint8List data) {
    if (data.isEmpty) return;
    _chunks.add(data);
    _buffered += data.length;
    while (true) {
      if (_need < 0) {
        if (_buffered < 4) return;
        final h = _take(4);
        _need = (h[1] << 16) | (h[2] << 8) | h[3];
      }
      if (_buffered < _need) return;
      final m = _take(_need);
      _need = -1;
      _onMessage(m);
    }
  }

  Uint8List _take(int n) {
    final first = _chunks.first;
    if (first.length >= n) {
      final out = Uint8List.sublistView(first, 0, n);
      if (first.length == n) {
        _chunks.removeAt(0);
      } else {
        _chunks[0] = Uint8List.sublistView(first, n);
      }
      _buffered -= n;
      return out;
    }
    final out = Uint8List(n);
    var at = 0;
    while (at < n) {
      final c = _chunks.first;
      final k = min(c.length, n - at);
      out.setRange(at, at + k, c);
      at += k;
      if (k == c.length) {
        _chunks.removeAt(0);
      } else {
        _chunks[0] = Uint8List.sublistView(c, k);
      }
    }
    _buffered -= n;
    return out;
  }

  void _onMessage(Uint8List m) {
    if (m.length < 64 || m[0] != 0xfe || m[1] != 0x53) return;
    final h = ByteData.sublistView(m);
    final status = h.getUint32(8, Endian.little);
    final credits = h.getUint16(14, Endian.little);
    final flags = h.getUint32(16, Endian.little);
    final id = h.getUint64(24, Endian.little);
    _credits += credits;
    _wakeCreditWaiters();
    // An interim "pending" answer (async): the real one follows.
    if (status == statusPending && flags & 0x2 != 0) return;
    final c = _pending.remove(id);
    if (c != null && !c.isCompleted) c.complete(_Reply(status, m));
  }

  void _fail(Object? error) {
    if (_closed) return;
    _closed = true;
    final e = SmbException(
        error == null ? 'connection closed' : 'connection lost: $error',
        status: 0);
    for (final c in _pending.values) {
      if (!c.isCompleted) c.completeError(e);
    }
    _pending.clear();
    _wakeCreditWaiters();
  }

  void _wakeCreditWaiters() {
    final w = List.of(_creditWaiters);
    _creditWaiters.clear();
    for (final c in w) {
      if (!c.isCompleted) c.complete();
    }
  }

  /// Sends [command] with [body]; resolves with the answer (any status:
  /// the caller decides). [charge] = credits it costs (big reads).
  Future<_Reply> _send(int command, List<int> body,
      {int charge = 1, bool tree = true, bool sign = true}) async {
    final cost =
        dialect == 0x0202 || command == _negotiate ? 1 : max(1, charge);
    while (_credits < cost && !_closed) {
      final w = Completer<void>();
      _creditWaiters.add(w);
      await w.future.timeout(requestTimeout, onTimeout: () {});
      if (_credits < cost && _pending.isEmpty) break; // never coming
    }
    if (_closed) throw SmbException('connection closed', status: 0);
    _credits -= cost;
    final id = _messageId;
    _messageId += cost;
    final h = ByteData(64);
    h.setUint32(0, 0x424d53fe, Endian.little); // \xFESMB
    h.setUint16(4, 64, Endian.little);
    h.setUint16(6, dialect == 0x0202 || command == _negotiate ? 0 : cost,
        Endian.little);
    h.setUint16(12, command, Endian.little);
    h.setUint16(14, max(cost, 64), Endian.little); // credits asked for
    final signIt = sign && _signRequired && _signingKey != null;
    h.setUint32(16, signIt ? 0x8 : 0, Endian.little);
    h.setUint64(24, id, Endian.little);
    h.setUint32(36, tree ? _treeId : 0, Endian.little);
    h.setUint64(40, _sessionId, Endian.little);
    final msg = Uint8List(64 + body.length)
      ..setRange(0, 64, h.buffer.asUint8List())
      ..setRange(64, 64 + body.length, body);
    if (signIt) {
      final mac = Hmac(sha256, _signingKey!).convert(msg).bytes;
      msg.setRange(48, 64, mac);
    }
    final reply = Completer<_Reply>();
    _pending[id] = reply;
    final frame = Uint8List(4 + msg.length)
      ..[1] = (msg.length >> 16) & 0xff
      ..[2] = (msg.length >> 8) & 0xff
      ..[3] = msg.length & 0xff
      ..setRange(4, 4 + msg.length, msg);
    _socket.add(frame);
    return reply.future.timeout(requestTimeout, onTimeout: () {
      _pending.remove(id);
      throw SmbException('no answer', status: 0, timedOut: true);
    });
  }

  static final _guid = Uint8List.fromList(
      List.generate(16, (_) => Random.secure().nextInt(256)));

  Future<void> _negotiateDialect() async {
    final b = ByteData(36 + 4);
    b.setUint16(0, 36, Endian.little);
    b.setUint16(2, 2, Endian.little); // dialect count
    b.setUint16(4, 1, Endian.little); // signing enabled
    b.setUint32(8, 0x4, Endian.little); // large MTU (2.1)
    b.buffer.asUint8List().setRange(12, 28, _guid);
    b.setUint16(36, 0x0202, Endian.little);
    b.setUint16(38, 0x0210, Endian.little);
    final r = await _send(_negotiate, b.buffer.asUint8List(),
        tree: false, sign: false);
    if (r.status != statusOk) {
      throw SmbException('negotiate', status: r.status);
    }
    final d = r.body;
    final securityMode = d.getUint16(2, Endian.little);
    dialect = d.getUint16(4, Endian.little);
    if (dialect != 0x0202 && dialect != 0x0210) {
      throw SmbException('dialect ${dialect.toRadixString(16)}',
          status: 0xC00000BB);
    }
    final caps = d.getUint32(24, Endian.little);
    _largeMtu = dialect == 0x0210 && caps & 0x4 != 0;
    _maxRead = d.getUint32(32, Endian.little);
    _signRequired = securityMode & 0x2 != 0;
  }

  Future<void> _login(String user, String password, String domain) async {
    // Leg 1: NEGOTIATE (in SPNEGO), the server answers with its CHALLENGE.
    var r = await _send(
        _sessionSetup, _sessionSetupBody(Ntlm.spnegoInit(Ntlm.negotiate())),
        tree: false, sign: false);
    if (r.status != statusMoreProcessing) {
      throw SmbException('session setup', status: r.status);
    }
    _sessionId = r.header.getUint64(40, Endian.little);
    final challenge = Ntlm.readChallenge(_securityBlob(r));
    if (challenge == null) {
      throw SmbException('no NTLM challenge', status: r.status);
    }
    // Leg 2: AUTHENTICATE.
    final auth = Ntlm.authenticate(challenge,
        user: user, password: password, domain: domain);
    r = await _send(
        _sessionSetup, _sessionSetupBody(Ntlm.spnegoResponse(auth.message)),
        tree: false, sign: false);
    if (r.status != statusOk) {
      throw SmbException('sign-in', status: r.status);
    }
    final sessionFlags = r.body.getUint16(2, Endian.little);
    final guest = sessionFlags & 0x3 != 0; // guest or null session
    if (sessionFlags & 0x4 != 0) {
      throw SmbException('encryption required', status: 0xC0000022);
    }
    // A guest / anonymous session has no key: nothing can be signed.
    _signingKey = guest ? null : auth.sessionKey;
    if (_signRequired && _signingKey == null) _signRequired = false;
  }

  static List<int> _sessionSetupBody(Uint8List token) {
    final b = ByteData(24);
    b.setUint16(0, 25, Endian.little);
    b.setUint8(3, 1); // signing enabled
    b.setUint16(12, 64 + 24, Endian.little);
    b.setUint16(14, token.length, Endian.little);
    return [...b.buffer.asUint8List(), ...token];
  }

  static Uint8List _securityBlob(_Reply r) {
    final off = r.body.getUint16(4, Endian.little);
    final len = r.body.getUint16(6, Endian.little);
    if (off + len > r.raw.length) return Uint8List(0);
    return Uint8List.sublistView(r.raw, off, off + len);
  }

  Future<void> _connectTree(String share) async {
    final path = Ntlm.utf16('\\\\$host\\$share');
    final b = ByteData(8);
    b.setUint16(0, 9, Endian.little);
    b.setUint16(4, 64 + 8, Endian.little);
    b.setUint16(6, path.length, Endian.little);
    final r = await _send(_treeConnect, [...b.buffer.asUint8List(), ...path],
        tree: false);
    if (r.status != statusOk) {
      throw SmbException('tree connect', status: r.status);
    }
    if (r.body.getUint8(2) != 1) {
      throw SmbException('not a shared folder', status: 0xC00000CC);
    }
    final shareFlags = r.body.getUint32(4, Endian.little);
    if (shareFlags & 0x8 != 0) {
      throw SmbException('encryption required', status: 0xC0000022);
    }
    _treeId = r.header.getUint32(36, Endian.little);
  }

  /// Opens [path] (backslashes, inside the share; '' = its root).
  Future<SmbHandle> _open(String path,
      {required int access, required int options}) async {
    final name = Ntlm.utf16(path);
    final b = ByteData(56);
    b.setUint16(0, 57, Endian.little);
    b.setUint32(4, 2, Endian.little); // impersonation
    b.setUint32(24, access, Endian.little);
    b.setUint32(32, 0x7, Endian.little); // share read / write / delete
    b.setUint32(36, 1, Endian.little); // FILE_OPEN
    b.setUint32(40, options, Endian.little);
    b.setUint16(44, 64 + 56, Endian.little);
    b.setUint16(46, name.length, Endian.little);
    final r = await _send(_create, [
      ...b.buffer.asUint8List(),
      ...name,
      if (name.isEmpty) 0,
    ]);
    if (r.status != statusOk) throw SmbException('open', status: r.status);
    final d = r.body;
    return SmbHandle._(
      Uint8List.fromList(r.raw.sublist(64 + 64, 64 + 80)),
      size: d.getUint64(48, Endian.little),
      modified: _fileTime(d.getUint64(24, Endian.little)),
      directory: d.getUint32(56, Endian.little) & 0x10 != 0,
    );
  }

  Future<void> _closeHandle(SmbHandle h) async {
    if (_closed) return;
    final b = ByteData(24);
    b.setUint16(0, 24, Endian.little);
    b.buffer.asUint8List().setRange(8, 24, h._id);
    try {
      await _send(_close, b.buffer.asUint8List());
    } catch (_) {}
  }

  /// Opens a file to [read] from.
  Future<SmbHandle> openFile(String path) =>
      _open(path, access: 0x00120089, options: 0x40);

  Future<void> closeFile(SmbHandle h) => _closeHandle(h);

  /// Up to [length] bytes of [h] from [offset]; fewer (or none) at the
  /// end of the file.
  Future<Uint8List> read(SmbHandle h, int offset, int length) async {
    // No bigger than the credits in hand (64 KB each), or it would wait.
    final n = min(min(length, readChunk), max(1, _credits) * 65536);
    final b = ByteData(49);
    b.setUint16(0, 49, Endian.little);
    b.setUint8(2, 0x50);
    b.setUint32(4, n, Endian.little);
    b.setUint64(8, offset, Endian.little);
    b.buffer.asUint8List().setRange(16, 32, h._id);
    final r = await _send(_read, b.buffer.asUint8List(),
        charge: (n + 65535) ~/ 65536);
    if (r.status == statusEndOfFile) return Uint8List(0);
    if (r.status != statusOk) throw SmbException('read', status: r.status);
    final off = r.body.getUint8(2);
    final len = r.body.getUint32(4, Endian.little);
    if (off + len > r.raw.length) {
      throw SmbException('short read', status: 0);
    }
    return Uint8List.sublistView(r.raw, off, off + len);
  }

  /// The entries of folder [path] ('' = the share's root), without `.`
  /// and `..`.
  Future<List<SmbEntry>> list(String path) async {
    final dir = await _open(path, access: 0x00100081, options: 0x1);
    final out = <SmbEntry>[];
    try {
      final pattern = Ntlm.utf16('*');
      var first = true;
      while (true) {
        final b = ByteData(32);
        b.setUint16(0, 33, Endian.little);
        b.setUint8(2, 0x01); // FileDirectoryInformation
        b.setUint8(3, first ? 0x1 : 0); // restart scans the first time
        b.buffer.asUint8List().setRange(8, 24, dir._id);
        b.setUint16(24, 64 + 32, Endian.little);
        b.setUint16(26, pattern.length, Endian.little);
        b.setUint32(28, 64 * 1024, Endian.little);
        first = false;
        final r = await _send(
            _queryDirectory, [...b.buffer.asUint8List(), ...pattern]);
        if (r.status == statusNoMoreFiles) break;
        if (r.status != statusOk) {
          throw SmbException('list', status: r.status);
        }
        final off = r.body.getUint16(2, Endian.little);
        final len = r.body.getUint32(4, Endian.little);
        if (len == 0) break;
        out.addAll(parseDirectoryInfo(
            Uint8List.sublistView(r.raw, off, min(r.raw.length, off + len))));
      }
    } finally {
      await _closeHandle(dir);
    }
    return out;
  }

  /// FileDirectoryInformation entries (MS-FSCC 2.4.10).
  static List<SmbEntry> parseDirectoryInfo(Uint8List buf) {
    final d = ByteData.sublistView(buf);
    final out = <SmbEntry>[];
    var at = 0;
    while (at + 64 <= buf.length) {
      final next = d.getUint32(at, Endian.little);
      final nameLen = d.getUint32(at + 60, Endian.little);
      if (at + 64 + nameLen > buf.length) break;
      final name = Ntlm.fromUtf16(buf.sublist(at + 64, at + 64 + nameLen));
      if (name != '.' && name != '..') {
        out.add(SmbEntry(
          name: name,
          size: d.getUint64(at + 40, Endian.little),
          modified: _fileTime(d.getUint64(at + 24, Endian.little)),
          directory: d.getUint32(at + 56, Endian.little) & 0x10 != 0,
        ));
      }
      if (next == 0) break;
      at += next;
    }
    return out;
  }

  /// [path] is a folder in the share.
  Future<bool> folderExists(String path) async {
    try {
      final h = await _open(path, access: 0x00100081, options: 0x1);
      await _closeHandle(h);
      return h.directory;
    } on SmbException catch (e) {
      if (e.notFound) return false;
      rethrow;
    }
  }

  /// Deletes file [path] (delete on close). False when it isn't there.
  Future<bool> delete(String path) async {
    try {
      final h = await _open(path, access: 0x00010080, options: 0x1040);
      await _closeHandle(h);
      return true;
    } on SmbException catch (e) {
      if (e.notFound) return false;
      rethrow;
    }
  }

  /// Free and total bytes of the share's disk, for this user.
  Future<({int free, int total})?> space() async {
    final root = await _open('', access: 0x00100081, options: 0x1);
    try {
      final b = ByteData(41);
      b.setUint16(0, 41, Endian.little);
      b.setUint8(2, 0x02); // filesystem
      b.setUint8(3, 7); // FileFsFullSizeInformation
      b.setUint32(4, 64, Endian.little);
      b.buffer.asUint8List().setRange(24, 40, root._id);
      final r = await _send(_queryInfo, b.buffer.asUint8List());
      if (r.status != statusOk) return null;
      final off = r.body.getUint16(2, Endian.little);
      final d = ByteData.sublistView(r.raw, off);
      final unit =
          d.getUint32(24, Endian.little) * d.getUint32(28, Endian.little);
      return (
        total: d.getUint64(0, Endian.little) * unit,
        free: d.getUint64(8, Endian.little) * unit,
      );
    } finally {
      await _closeHandle(root);
    }
  }

  Future<void> close() async {
    if (!_closed) {
      try {
        if (_treeId != 0) {
          final b = ByteData(4)..setUint16(0, 4, Endian.little);
          await _send(_treeDisconnect, b.buffer.asUint8List())
              .timeout(const Duration(seconds: 2));
        }
        if (_sessionId != 0) {
          final b = ByteData(4)..setUint16(0, 4, Endian.little);
          await _send(_logoff, b.buffer.asUint8List(), tree: false)
              .timeout(const Duration(seconds: 2));
        }
      } catch (_) {}
    }
    _fail(null);
    await _sub?.cancel();
    _socket.destroy();
  }

  static DateTime _fileTime(int ft) => DateTime.fromMillisecondsSinceEpoch(
      ft == 0 ? 0 : ft ~/ 10000 - 11644473600000);
}

class _Reply {
  _Reply(this.status, this.raw)
      : header = ByteData.sublistView(raw, 0, 64),
        body = ByteData.sublistView(raw, 64);

  final int status;
  final Uint8List raw;
  final ByteData header;
  final ByteData body;
}

/// An open file or folder.
class SmbHandle {
  SmbHandle._(this._id,
      {required this.size, required this.modified, required this.directory});

  final Uint8List _id;
  final int size;
  final DateTime modified;
  final bool directory;
}

/// A file or folder in a listing.
class SmbEntry {
  const SmbEntry({
    required this.name,
    required this.size,
    required this.modified,
    required this.directory,
  });

  final String name;
  final int size;
  final DateTime modified;
  final bool directory;
}

/// An SMB request the server refused ([status] = its NT status), or a
/// connection that went away.
class SmbException implements Exception {
  SmbException(this.step, {required this.status, this.timedOut = false});

  final String step;
  final int status;
  final bool timedOut;

  static const logonFailure = 0xC000006D;
  static const accessDenied = 0xC0000022;
  static const badNetworkName = 0xC00000CC;
  static const notSupported = 0xC00000BB;

  bool get notFound =>
      status == 0xC0000034 || // OBJECT_NAME_NOT_FOUND
      status == 0xC000003A || // OBJECT_PATH_NOT_FOUND
      status == 0xC000000F; // NO_SUCH_FILE

  bool get wrongLogin =>
      status == logonFailure ||
      status == accessDenied ||
      status == 0xC000006E || // ACCOUNT_RESTRICTION
      status == 0xC0000072 || // ACCOUNT_DISABLED
      status == 0xC0000071 || // PASSWORD_EXPIRED
      status == 0xC0000064 || // NO_SUCH_USER
      // An unknown user on Windows falls to Guest, which may not sign in
      // from the network (LOGON_TYPE_NOT_GRANTED).
      status == 0xC000015B;

  @override
  String toString() =>
      'SmbException($step, 0x${status.toRadixString(16).padLeft(8, '0')}'
      '${timedOut ? ', timed out' : ''})';
}
