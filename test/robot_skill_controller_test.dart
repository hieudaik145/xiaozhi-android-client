import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:ai_assistant/models/robot_skill_registry.dart';
import 'package:ai_assistant/services/robot_skill_controller.dart';
import 'package:flutter_test/flutter_test.dart';

class FakePlatform implements RobotSkillPlatform {
  String? storage = '';
  bool failSave = false, handoff = true;
  final calls = <(String, Object?)>[];
  Completer<Object?>? gate;
  String? gatedMethod;
  @override
  Future<Object?> call(String method, [Object? args]) async {
    calls.add((method, args));
    if (method == gatedMethod && gate != null) return gate!.future;
    if (method == 'load') return storage;
    if (method == 'save') {
      if (failSave) return false;
      storage = args as String;
      return true;
    }
    if (method == 'battery') return 72;
    if (method == 'volume') return 30;
    if (method == 'stop') return true;
    return handoff;
  }
}

void main() {
  late FakePlatform platform;
  late RobotSkillController controller;
  late DateTime date;
  Future<void> run(String command) async {
    controller.propose(command);
    await controller.execute();
  }

  setUp(() async {
    platform = FakePlatform();
    date = DateTime(2026, 12, 24, 7, 5);
    controller = RobotSkillController(
      platform: platform,
      now: () => date,
      random: Random(2),
    );
    await controller.load();
    platform.calls.clear();
  });
  tearDown(() => controller.dispose());

  test('proposal is side-effect free and execution is exactly once', () async {
    controller.propose('Báo thức 07:30');
    expect(controller.pending?.skill, RobotSkill.alarm);
    expect(platform.calls, isEmpty);
    await controller.execute();
    await controller.execute();
    expect(platform.calls.length, 1);
    expect(platform.calls.single.$1, 'alarm');
    expect(platform.calls.single.$2, {'hour': 7, 'minute': 30});
    expect(controller.message, contains('Kiểm tra'));
  });
  test(
    'unknown/low confidence/unsupported replaces old pending action',
    () async {
      for (final phrase in [
        'Mua đồ',
        'Đừng mở nhạc',
        'Tắt nguồn',
        'Hát một bài',
        'Hộp nhạc',
      ]) {
        controller.propose('Chụp ảnh');
        controller.propose(phrase);
        expect(controller.pending, isNull);
        await controller.execute();
      }
      controller.propose('Tăng âm lượng', confidence: .5);
      await controller.execute();
      expect(platform.calls, isEmpty);
    },
  );
  test('local clock/game do not invoke device/platform', () async {
    await run('Mấy giờ rồi');
    expect(controller.message, contains('7 giờ 5 phút'));
    await run('Hôm nay thứ mấy');
    expect(controller.message, contains('Thứ 5'));
    await run('Tung xúc xắc');
    expect(
      int.parse(controller.effect.split(':').last),
      inInclusiveRange(1, 6),
    );
    await run('Kéo búa bao');
    controller.playRps(1);
    expect(controller.message, contains('Búa'));
    expect(platform.calls, isEmpty);
  });
  test('timer, maps and media handoff sends exact typed slots', () async {
    await run('Hẹn giờ 2 phút');
    await run('Robot ơi, tìm trên bản đồ Hồ Hoàn Kiếm');
    await run('Tăng âm lượng');
    expect(platform.calls, [
      ('timer', 120),
      ('maps', 'Hồ Hoàn Kiếm'),
      ('volume', 'up'),
    ]);
    expect(controller.message, contains('30%'));
  });
  test('failure does not claim external success', () async {
    platform.handoff = false;
    await run('Hẹn giờ 10 giây');
    expect(controller.message, contains('Chưa thực hiện thao tác'));
    await run('Chụp ảnh');
    expect(controller.message, isNot(contains('Đã mở Camera')));
    await run('Bật đếm bước chân');
    expect(controller.effect, isNot('steps'));
    expect(controller.message, contains('Không có cảm biến'));
  });
  test('note confirmed, persisted, restored, deleted', () async {
    controller.propose('Ghi chú: Mua sữa!');
    expect(controller.notes, isEmpty);
    expect(platform.calls, isEmpty);
    await controller.execute();
    expect(controller.notes.single['text'], 'Mua sữa!');
    expect((jsonDecode(platform.storage!) as Map)['schema'], 1);
    final restored = RobotSkillController(platform: platform);
    await restored.load();
    expect(restored.notes, controller.notes);
    await restored.deleteNote(restored.notes.single['id']!);
    expect(restored.notes, isEmpty);
    restored.dispose();
  });
  test('negative save acknowledgment preserves existing local state', () async {
    await run('Ghi chú: cũ');
    final before = platform.storage;
    platform.failSave = true;
    await run('Ghi chú: mới');
    expect(controller.notes.single['text'], 'cũ');
    expect(platform.storage, before);
    expect(controller.message, contains('Chưa thực hiện'));
    await controller.deleteNote(controller.notes.single['id']!);
    expect(controller.notes.single['text'], 'cũ');
    expect(controller.message, contains('Chưa xóa'));
    await run('Đeo kính');
    expect(controller.sticker, '');
    await run('Trồng cây');
    expect(controller.plantLevel, 0);
  });
  test('invalid load cannot silently overwrite local storage', () async {
    for (final bad in ['not json', '{"schema":2,"notes":[]}', null]) {
      platform.storage = bad;
      final broken = RobotSkillController(platform: platform);
      await broken.load();
      expect(broken.loaded, isFalse, reason: bad.toString());
      broken.propose('Ghi chú: test');
      await broken.execute();
      expect(platform.storage, bad);
      broken.dispose();
    }
    expect(platform.calls.where((c) => c.$1 == 'save'), isEmpty);
  });
  test('plant grows only once per local day and sticker persists', () async {
    await run('Tưới cây');
    expect(controller.plantLevel, 0);
    await run('Trồng cây');
    expect(controller.plantLevel, 1);
    await run('Tưới cây');
    expect(controller.plantLevel, 1);
    date = date.add(const Duration(days: 1));
    await run('Tưới cây');
    await run('Tưới cây');
    expect(controller.plantLevel, 2);
    await run('Đeo kính');
    expect(controller.sticker, 'glasses');
    final restored = RobotSkillController(platform: platform);
    await restored.load();
    expect(restored.plantLevel, 2);
    expect(restored.sticker, 'glasses');
    restored.dispose();
    await run('Tháo kính');
    expect(controller.sticker, '');
  });
  test('sleep stops running stopwatch; wake does not start capture', () async {
    await run('Bật bấm giờ');
    expect(controller.stopwatch.isRunning, isTrue);
    await run('Nghỉ đi');
    expect(controller.stopwatch.isRunning, isFalse);
    expect(controller.sleeping, isTrue);
    controller.wake();
    expect(controller.sleeping, isFalse);
    expect(platform.calls, [('stop', null)]);
  });
  test(
    'cancellation suppresses stale response and blocks concurrent confirm',
    () async {
      platform.gatedMethod = 'stop';
      platform.gate = Completer<Object?>();
      controller.propose('Nghỉ đi');
      final executing = controller.execute();
      final stopping = controller.stop();
      expect(controller.busy, isTrue);
      controller.propose('Chụp ảnh');
      expect(controller.pending, isNull);
      platform.gate!.complete(true);
      await Future.wait([executing, stopping]);
      expect(controller.sleeping, isFalse);
      expect(controller.effect, 'idle');
      expect(controller.busy, isFalse);
      expect(controller.message, isNot(contains('Đang nghỉ')));
    },
  );
  test('cancel a late handoff result; no duplicate native call', () async {
    platform.gatedMethod = 'camera';
    platform.gate = Completer<Object?>();
    controller.propose('Chụp ảnh');
    final executing = controller.execute();
    await controller.execute();
    await controller.stop();
    expect(controller.busy, isTrue);
    platform.gate!.complete(true);
    await executing;
    expect(controller.message, isNot(contains('Đã mở Camera')));
    expect(platform.calls.where((c) => c.$1 == 'camera').length, 1);
    expect(controller.busy, isFalse);
  });
  test('pending note save completes at most once after stop', () async {
    platform.gatedMethod = 'save';
    platform.gate = Completer<Object?>();
    controller.propose('Ghi chú: một');
    final saving = controller.execute();
    await Future<void>.delayed(Duration.zero);
    await controller.stop();
    controller.propose('Ghi chú: hai');
    expect(controller.pending, isNull);
    platform.gate!.complete(true);
    await saving;
    expect(controller.notes.single['text'], 'một');
    expect(controller.effect, 'idle');
    expect(controller.message, isNot(contains('Đã lưu ghi chú')));
  });
  test('repeated load does not overwrite a live snapshot', () async {
    await run('Ghi chú: giữ nguyên');
    platform.storage = '';
    await controller.load();
    expect(controller.notes.single['text'], 'giữ nguyên');
    expect(platform.calls.where((c) => c.$1 == 'load'), isEmpty);
  });

  test(
    'malformed note snapshot is rejected rather than partially recovered',
    () async {
      platform.storage = jsonEncode({
        'schema': 1,
        'notes': [
          {'id': 'x', 'text': 17, 'date': '2026-12-24'},
        ],
        'plantLevel': 0,
        'wateredDay': '',
        'sticker': '',
      });
      final restored = RobotSkillController(platform: platform);
      await restored.load();
      expect(restored.loaded, isFalse);
      expect(restored.notes, isEmpty);
      restored.propose('Trồng cây');
      await restored.execute();
      expect(platform.calls.where((c) => c.$1 == 'save'), isEmpty);
      restored.dispose();
    },
  );
  test(
    'active step and clock state remains observable during other proposals',
    () async {
      await run('Bật đếm bước chân');
      expect(controller.stepsActive, isTrue);
      await run('Bật bấm giờ');
      expect(controller.stopwatch.isRunning, isTrue);
      controller.propose('Không biết');
      expect(controller.stepsActive, isTrue);
      expect(controller.stopwatch.isRunning, isTrue);
      await run('Chào buổi sáng');
      expect(controller.stepsActive, isTrue);
      expect(controller.stopwatch.isRunning, isTrue);
      await run('Dừng đếm bước chân');
      expect(controller.stepsActive, isFalse);
      expect(controller.stopwatch.isRunning, isTrue);
      await run('Bật đếm bước chân');
      await controller.stop();
      expect(controller.stepsActive, isFalse);
      expect(controller.stopwatch.isRunning, isFalse);
    },
  );
}
