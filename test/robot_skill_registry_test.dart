import 'package:ai_assistant/models/robot_skill_registry.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final sample in RobotSkillRegistry.examples) {
    test('catalog: ' + sample.title, () {
      final intent = RobotSkillRegistry.parse(sample.phrase);
      expect(intent, isNotNull);
      expect(intent!.skill, isNot(RobotSkill.unsupported));
    });
  }
  test('accent, case, punctuation and optional wake prefix', () {
    for (final text in [
      'TĂNG ÂM LƯỢNG!',
      ' tang am luong ',
      'Robot ơi, tăng âm lượng!',
      'Hey robot, tang am luong',
      'Ta\u0306ng âm lươ\u0323ng',
    ]) {
      expect(
        RobotSkillRegistry.parse(text)?.skill,
        RobotSkill.volumeUp,
        reason: text,
      );
    }
  });
  test('unknown, negated, long, injected and multi-intent do not match', () {
    for (final text in [
      '',
      '   ',
      'Đừng tăng âm lượng',
      'Tăng âm lượng rồi chụp ảnh',
      'Hãy tăng âm lượng và tắt tiếng',
      'I do not want to take a photo',
      'Tôi muốn nói về tăng âm lượng',
      'Robot ơi',
      'Robot ơi tắt tiếng rồi mở nhạc',
      'xx tăng âm lượng xx',
      'Hẹn giờ 10 giây rồi chụp ảnh',
      'Báo thức 07:30 rồi mở nhạc',
      'Tìm trên bản đồ https://example.com',
      'Tìm trên bản đồ a<b',
      List.filled(1501, 'a').join(),
    ]) {
      expect(RobotSkillRegistry.parse(text), isNull, reason: text);
    }
  });
  test('confidence rejects invalid and below threshold', () {
    for (final score in [-1.0, 0.0, 0.799, 1.01, double.nan, double.infinity]) {
      expect(RobotSkillRegistry.parse('Chụp ảnh', confidence: score), isNull);
    }
    for (final score in [0.8, 1.0, null]) {
      expect(
        RobotSkillRegistry.parse('Chụp ảnh', confidence: score)?.skill,
        RobotSkill.camera,
      );
    }
  });
  test('timer slots and limits', () {
    final cases = {
      'Hẹn giờ 1 giây': 1,
      'Đặt hẹn giờ 5 phút': 300,
      'Hẹn giờ 24 giờ': 86400,
      'set a timer for 60 seconds': 60,
    };
    cases.forEach((phrase, seconds) {
      final command = RobotSkillRegistry.parse(phrase)!;
      expect(command.skill, RobotSkill.timer);
      expect(command.number, seconds);
    });
    for (final text in [
      'Hẹn giờ 0 giây',
      'Hẹn giờ 25 giờ',
      'Hẹn giờ 86401 giây',
      'Hẹn giờ 999999 giờ',
    ]) {
      expect(RobotSkillRegistry.parse(text)?.skill, RobotSkill.unsupported);
    }
    for (final text in [
      'Hẹn giờ -1 giây',
      'Hẹn giờ 1.5 giờ',
      'Hẹn giờ 10',
      'Hẹn giờ 1234567 giây',
    ]) {
      expect(RobotSkillRegistry.parse(text), isNull);
    }
  });
  test('alarm strict 24-hour HH:mm', () {
    for (final text in [
      'Báo thức 00:00',
      'Đặt báo thức 23:59',
      'Báo thức 7:05',
    ]) {
      expect(RobotSkillRegistry.parse(text)?.skill, RobotSkill.alarm);
    }
    final valid = RobotSkillRegistry.parse('Báo thức 23:59')!;
    expect(valid.number, 23);
    expect(valid.minute, 59);
    for (final text in ['Báo thức 24:00', 'Báo thức 07:60']) {
      expect(RobotSkillRegistry.parse(text)?.skill, RobotSkill.unsupported);
    }
    expect(RobotSkillRegistry.parse('Báo thức 7:5'), isNull);
    expect(RobotSkillRegistry.parse('Báo thức 07:30 ngày mai'), isNull);
  });
  test('maps and note slots preserve raw accents and strip wake prefix', () {
    for (final text in [
      'Tìm trên bản đồ Hồ Hoàn Kiếm',
      'Robot ơi, tìm trên bản đồ Hồ Hoàn Kiếm',
      'Hey robot tìm trên bản đồ Hồ Hoàn Kiếm',
      'Chỉ đường đến Hồ Hoàn Kiếm',
    ]) {
      expect(
        RobotSkillRegistry.parse(text)?.value,
        'Hồ Hoàn Kiếm',
        reason: text,
      );
    }
    final command =
        RobotSkillRegistry.parse('Robot ơi, Ghi chú: Mua sữa Đà Lạt!')!;
    expect(command.skill, RobotSkill.noteAdd);
    expect(command.number, 1);
    expect(command.value, 'Mua sữa Đà Lạt!');
    expect(RobotSkillRegistry.parse('Ghi chú:     '), isNull);
    expect(
      RobotSkillRegistry.parse('Ghi chú: ' + List.filled(1001, "x").join()),
      isNull,
    );
    expect(
      RobotSkillRegistry.parse(
        'Tìm trên bản đồ ' + List.filled(161, "x").join(),
      ),
      isNull,
    );
  });
  test('unsupported actions never become another action', () {
    for (final text in [
      'Tắt nguồn',
      'Quay trái',
      'Add new friend',
      'Bạn thấy gì',
      'Do you know me',
      'Hát một bài',
      'Hộp nhạc',
      'Sing a song',
      'Music box',
    ]) {
      expect(RobotSkillRegistry.parse(text)?.skill, RobotSkill.unsupported);
    }
    expect(RobotSkillRegistry.parse('Bật đèn')?.value, '');
    expect(RobotSkillRegistry.parse('Đèn màu tím')?.value, 'tim');
  });
  test('spoken Vietnamese note captures literal payload without colon', () {
    for (final phrase in [
      'Ghi chú mua sữa',
      'Robot ơi, ghi chú mua sữa',
      'Lưu ý tưởng mua sữa',
    ]) {
      final command = RobotSkillRegistry.parse(phrase)!;
      expect(command.skill, RobotSkill.noteAdd);
      expect(command.value, 'mua sữa');
    }
    expect(RobotSkillRegistry.parse('Ghi chúx mua sữa'), isNull);
    expect(RobotSkillRegistry.parse('Đừng ghi chú mua sữa'), isNull);
  });

  test(
    'spoken Vietnamese timer parses bounded integer but rejects compound requests',
    () {
      final cases = {
        'Hẹn giờ một phút': 60,
        'Hẹn giờ mười phút': 600,
        'Đặt hẹn giờ hai mươi lăm phút': 1500,
        'Hẹn giờ chín mươi chín giây': 99,
        'Hẹn giờ mười một giây': 11,
      };
      cases.forEach(
        (phrase, seconds) =>
            expect(RobotSkillRegistry.parse(phrase)?.number, seconds),
      );
      for (final text in [
        'Hẹn giờ một phút rưỡi',
        'Hẹn giờ hai hoặc ba phút',
        'Hẹn giờ hai phút rồi tăng âm lượng',
        'Hẹn giờ khoảng mười phút',
        'Hẹn giờ một trăm phút',
      ]) {
        expect(RobotSkillRegistry.parse(text), isNull);
      }
    },
  );
}
