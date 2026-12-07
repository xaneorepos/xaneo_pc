import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xaneo/services/webrtc/call_manager.dart';
import 'package:xaneo/services/webrtc/webrtc_signaling_service.dart';

class _Signaling extends WebRTCSignalingService {
  final rejectedCallIds = <String>[];

  @override
  void rejectCall(String callId, {String reason = 'rejected'}) {
    rejectedCallIds.add(callId);
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const windowChannel = MethodChannel('window_manager');
  late _Signaling signaling;
  late CallManager manager;

  setUp(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      windowChannel,
      (_) async => true,
    );
    signaling = _Signaling();
    manager = CallManager(signalingService: signaling);
  });

  tearDown(() {
    manager.dispose();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      windowChannel,
      null,
    );
  });

  test('the same incoming call can arrive from push and signaling', () async {
    manager.handlePushIncomingCall({'call_id': 42});
    signaling.onIncomingCall!({'call_id': '42'});
    expect(signaling.rejectedCallIds, isEmpty);
    expect(manager.state, CallState.incoming);

    signaling.onIncomingCall!({'call_id': '43'});
    expect(signaling.rejectedCallIds, ['43']);
    expect(manager.activeCallId, '42');
  });

  test('terminal events apply only to the matching active call', () async {
    signaling.onIncomingCall!({'call_id': '42'});
    signaling.onCallRejected!({'call_id': '41'});
    signaling.onCallEnded!({'call_id': '41'});
    signaling.onCallAnsweredElsewhere!({'call_id': '41'});
    signaling.onGroupCallEnded!({'group_call_id': '42'});
    await manager.rejectCallById('41');
    expect(manager.state, CallState.incoming);
    expect(manager.activeCallId, '42');

    signaling.onCallEnded!({'call_id': '42'});
    expect(manager.state, CallState.idle);
  });
}
