import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'bridge_api.dart';

/// A resumable byte stream for a Codex TUI peer. It never submits terminal
/// commands through the language-model prompt API.
class BridgeTerminalConnection extends ChangeNotifier {
  BridgeTerminalConnection(this.api, this.sessionId);
  final BridgeApi api;
  final String sessionId;
  final _output = StreamController<Map<String, Object?>>.broadcast();
  Stream<Map<String, Object?>> get output => _output.stream;
  String? terminalId;
  String? error;
  bool ready = false;
  bool ended = false;
  bool suspended = false;
  int _inputEpoch = 0;
  bool _closed = false;
  bool _disposed = false;
  bool _paused = false;
  int _sequence = 0;
  int _generation = 0;
  int _cols = 80, _rows = 24;
  StreamSubscription<Map<String, Object?>>? _subscription;
  Timer? _retry, _flush, _resize;
  final _pending = StringBuffer();
  Future<void> _writes = Future.value();

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> start(int cols, int rows) async {
    _cols = cols.clamp(20, 400);
    _rows = rows.clamp(4, 300);
    try {
      final id = await api.openTerminal(sessionId, _cols, _rows);
      if (_closed) {
        await api.closeTerminal(sessionId, id);
        return;
      }
      terminalId = id;
      ready = true;
      error = null;
      _attach();
      _notify();
    } on Object catch (failure) {
      error = failure.toString();
      _notify();
    }
  }

  void _attach() {
    if (_closed || _paused || ended || terminalId == null) return;
    final generation = ++_generation;
    _subscription = api
        .terminalEvents(sessionId, terminalId!, _sequence)
        .listen(
          (frame) {
            if (_closed || generation != _generation) return;
            if (frame['connected'] == true) {
              ready = !suspended;
              error = null;
              _notify();
              return;
            }
            final sequence = (frame['sequence'] as num?)?.toInt() ?? 0;
            if (sequence <= _sequence) return;
            _sequence = sequence;
            error = null;
            if (frame['suspended'] == true || frame['reset'] == true) {
              // Never send keys queued for the old TUI to its replacement.
              _discardInput();
              suspended = frame['suspended'] == true;
              ready = !suspended;
              if (ready) resize(_cols, _rows);
            }
            if (frame['exit'] != null) {
              if (frame['restoreFailed'] == true) {
                error = 'Impossible de rouvrir un terminal du Bridge.';
              }
              suspended = false;
              ended = true;
              ready = false;
            }
            _output.add(frame);
            _notify();
          },
          onError: (Object failure) {
            if (_closed || _paused || generation != _generation) return;
            error = failure.toString();
            _notify();
            _retry?.cancel();
            _retry = Timer(const Duration(seconds: 1), _attach);
          },
          onDone: () {
            if (!_closed && !_paused && !ended && generation == _generation) {
              _retry = Timer(const Duration(seconds: 1), _attach);
            }
          },
          cancelOnError: true,
        );
  }

  void send(String data) {
    if (_closed || _paused || !ready || ended || data.isEmpty) return;
    _pending.write(data);
    _flush ??= Timer(const Duration(milliseconds: 16), _sendPending);
  }

  void _sendPending() {
    _flush = null;
    final bytes = utf8.encode(_pending.toString());
    _pending.clear();
    for (var start = 0; start < bytes.length; start += 12 * 1024) {
      final data = base64Encode(
        bytes.sublist(start, min(start + 12 * 1024, bytes.length)),
      );
      _write({'data': data});
    }
  }

  void _discardInput() {
    _inputEpoch++;
    _flush?.cancel();
    _flush = null;
    _resize?.cancel();
    _pending.clear();
  }

  void _write(Map<String, Object?> value) {
    final epoch = _inputEpoch;
    final id = terminalId;
    _writes = _writes
        .then((_) async {
          if (epoch == _inputEpoch &&
              !_closed &&
              !_paused &&
              ready &&
              id != null &&
              id == terminalId) {
            await api.terminalInput(sessionId, id, value);
          }
        })
        .catchError((Object failure) {
          if (epoch != _inputEpoch || _closed || ended) return;
          error = failure.toString();
          ready = false;
          _notify();
        });
  }

  void resize(int cols, int rows) {
    _cols = cols.clamp(20, 400);
    _rows = rows.clamp(4, 300);
    _resize?.cancel();
    _resize = Timer(
      const Duration(milliseconds: 80),
      () => _write({'cols': _cols, 'rows': _rows}),
    );
  }

  Future<void> pause() async {
    _paused = true;
    _generation++;
    _retry?.cancel();
    _discardInput();
    await _subscription?.cancel();
  }

  void resume() {
    if (!_closed) {
      _paused = false;
      _attach();
      resize(_cols, _rows);
    }
  }

  Future<void> reconnect() async {
    if (_closed) return;
    _generation++;
    _retry?.cancel();
    await _subscription?.cancel();
    final previous = terminalId;
    terminalId = null;
    _sequence = 0;
    ready = false;
    ended = false;
    error = null;
    suspended = false;
    _discardInput();
    if (previous != null) {
      unawaited(
        api.closeTerminal(sessionId, previous).catchError((Object _) {}),
      );
    }
    _notify();
    await start(_cols, _rows);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _generation++;
    _retry?.cancel();
    _flush?.cancel();
    _resize?.cancel();
    await _subscription?.cancel();
    final id = terminalId;
    if (id != null) {
      try {
        await api.closeTerminal(sessionId, id);
      } on Object {
        /* Host expires an unreachable TUI. */
      }
    }
    await _output.close();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(close());
    super.dispose();
  }
}
