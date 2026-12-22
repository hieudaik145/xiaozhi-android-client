import 'dart:async';

import '../models/xiaozhi_config.dart';
import 'xiaozhi_ota_service.dart';
import 'xiaozhi_websocket_manager.dart';

enum XiaozhiCheckOutcome {
  verified,
  busy,
  invalidAddress,
  rejected,
  closedBeforeHello,
  tlsError,
  noHello,
  invalidHello,
  timedOut,
  unavailable,
  cancelled,
  stale,
}

/// App chat uses can coexist as before. A temporary check must not overlap any
/// app chat dial, retry, live call or closing socket. Acquire synchronously
/// before starting any network work, so a new chat cannot race the check.
class XiaozhiNetworkActivity {
  static final shared = XiaozhiNetworkActivity();
  int _conversations = 0;
  bool _checking = false;

  void Function()? beginConversation() {
    if (_checking) return null;
    _conversations++;
    var released = false;
    return () {
      if (released) return;
      released = true;
      _conversations--;
    };
  }

  void Function()? _beginCheck() {
    if (_checking || _conversations != 0) return null;
    _checking = true;
    return () => _checking = false;
  }
}

class XiaozhiConnectionCheck {
  XiaozhiConnectionCheck({
    XiaozhiNetworkActivity? activity,
    XiaozhiSocketOpener? openSocket,
    this.timeout = const Duration(seconds: 8),
  }) : _activity = activity ?? XiaozhiNetworkActivity.shared,
       _openSocket = openSocket;

  final XiaozhiNetworkActivity _activity;
  final XiaozhiSocketOpener? _openSocket;
  final Duration timeout;
  _CheckAttempt? _attempt;

  Future<XiaozhiCheckOutcome> run(XiaozhiConfig profile) async {
    if (_attempt != null) return XiaozhiCheckOutcome.busy;
    final release = _activity._beginCheck();
    if (release == null) return XiaozhiCheckOutcome.busy;
    try {
      XiaozhiWebSocketManager.endpointFor(profile.websocketUrl, profile.token);
      if (profile.otaEndpoint case final ota?) {
        if (profile.clientId?.trim().isNotEmpty != true) {
          release();
          return XiaozhiCheckOutcome.invalidAddress;
        }
        // Validate the saved OTA authority exactly like a regular chat. This
        // does not open OTA or create/change any device or profile.
        XiaozhiOtaSession.trustedWebsocket(
          XiaozhiOtaSession.parseEndpoint(ota),
          profile.websocketUrl,
          profile.token,
        );
      }
    } on Object {
      release();
      return XiaozhiCheckOutcome.invalidAddress;
    }

    var awaitingHello = false;
    final attempt =
        _attempt = _CheckAttempt(
          XiaozhiWebSocketManager(
            deviceId: profile.macAddress,
            clientId: profile.clientId,
            checkOnly: true,
            openSocket: _openSocket,
            timeout: timeout,
            retryDelays: const [],
            onState: (state, _) {
              if (state == XiaozhiConnectionState.awaitingHello) {
                awaitingHello = true;
              }
            },
            onMessage: (_) {},
          ),
        );
    // The deadline spans the upgrade and hello together. Socket teardown is
    // bounded separately; a late dial still owns the network reservation.
    final deadline = Timer(timeout, () {
      attempt.finish(
        awaitingHello
            ? XiaozhiCheckOutcome.noHello
            : XiaozhiCheckOutcome.timedOut,
      );
    });
    unawaited(
      attempt.manager
          .connect(profile.websocketUrl, profile.token)
          .then<void>(
            (_) => attempt.finish(XiaozhiCheckOutcome.verified),
            onError:
                (Object error, StackTrace _) => attempt.finish(_outcome(error)),
          ),
    );

    try {
      return await attempt.result.future;
    } finally {
      deadline.cancel();
      await attempt.close();
      if (identical(_attempt, attempt)) _attempt = null;
      attempt.manager.releaseWhenQuiescent(release);
    }
  }

  Future<void> cancel() async {
    final attempt = _attempt;
    if (attempt == null) return;
    attempt.finish(XiaozhiCheckOutcome.cancelled);
    await attempt.close();
  }

  static XiaozhiCheckOutcome _outcome(Object error) => switch (error) {
    XiaozhiConnectionException(:final failure) => switch (failure) {
      XiaozhiConnectionFailure.invalidEndpoint =>
        XiaozhiCheckOutcome.invalidAddress,
      XiaozhiConnectionFailure.unauthorized ||
      XiaozhiConnectionFailure.httpRejected => XiaozhiCheckOutcome.rejected,
      XiaozhiConnectionFailure.closedBeforeHello =>
        XiaozhiCheckOutcome.closedBeforeHello,
      XiaozhiConnectionFailure.tls => XiaozhiCheckOutcome.tlsError,
      XiaozhiConnectionFailure.helloMissing => XiaozhiCheckOutcome.noHello,
      XiaozhiConnectionFailure.protocol => XiaozhiCheckOutcome.invalidHello,
      XiaozhiConnectionFailure.timedOut => XiaozhiCheckOutcome.timedOut,
      XiaozhiConnectionFailure.cancelled => XiaozhiCheckOutcome.cancelled,
      XiaozhiConnectionFailure.checkInProgress => XiaozhiCheckOutcome.busy,
      XiaozhiConnectionFailure.unavailable => XiaozhiCheckOutcome.unavailable,
    },
    _ => XiaozhiCheckOutcome.unavailable,
  };
}

class _CheckAttempt {
  _CheckAttempt(this.manager);

  final XiaozhiWebSocketManager manager;
  final result = Completer<XiaozhiCheckOutcome>();
  Future<void>? _closing;

  void finish(XiaozhiCheckOutcome outcome) {
    if (!result.isCompleted) result.complete(outcome);
  }

  Future<void> close() => _closing ??= manager.disconnect();
}
