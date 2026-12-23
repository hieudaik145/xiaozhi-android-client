import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../models/robot_skill_registry.dart';

abstract interface class RobotSkillPlatform {
  Future<Object?> call(String method, [Object? arguments]);
}

class AndroidRobotSkillPlatform implements RobotSkillPlatform {
  static const channel = MethodChannel('robotai/skills');
  @override
  Future<Object?> call(String method, [Object? arguments]) =>
      channel.invokeMethod<Object?>(method, arguments);
}

class RobotSkillController extends ChangeNotifier {
  RobotSkillController({
    RobotSkillPlatform? platform,
    DateTime Function()? now,
    Random? random,
  }) : platform = platform ?? AndroidRobotSkillPlatform(),
       now = now ?? DateTime.now,
       random = random ?? Random.secure();
  final RobotSkillPlatform platform;
  final DateTime Function() now;
  final Random random;
  final stopwatch = Stopwatch();
  List<Map<String, String>> notes = [];
  int plantLevel = 0;
  String wateredDay = '', sticker = '', effect = 'idle';
  String message =
      'Nói một lệnh ngắn hoặc nhập để thử. Chưa có hành động nào được thực hiện.';
  String transcript = '';
  String status = 'Sẵn sàng';
  SkillIntent? pending;
  bool busy = false, loaded = false, disposed = false, sleeping = false;
  bool get canExecute => pending != null && !busy && loaded && !disposed;
  int _stopping = 0;
  bool _operation = false;
  bool _loading = false;
  void _refreshBusy() {
    busy = _operation || _stopping > 0;
  }

  bool stepsActive = false;
  int _generation = 0;
  Timer? _ticker;
  Future<void> _saveTail = Future.value();

  void changed() {
    if (!disposed) notifyListeners();
  }

  Future<void> load() async {
    if (loaded || _loading || disposed) return;
    _loading = true;
    try {
      final data = await platform.call('load');
      if (disposed) return;
      if (data is! String) throw const FormatException('load');
      if (data.isNotEmpty) {
        final map = jsonDecode(data) as Map;
        final list = map['notes'];
        final level = map['plantLevel'];
        final day = map['wateredDay'];
        final accessory = map['sticker'];
        if (map['schema'] != 1 ||
            list is! List ||
            list.length > 100 ||
            level is! int ||
            level < 0 ||
            level > 10 ||
            day is! String ||
            (day.isNotEmpty && DateTime.tryParse(day) == null) ||
            !['', 'glasses'].contains(accessory)) {
          throw const FormatException('schema');
        }
        // Reject malformed snapshots rather than silently dropping records
        // and later overwriting the original file with a partial recovery.
        final validated = <Map<String, String>>[];
        final ids = <String>{};
        for (final item in list) {
          if (item is! Map ||
              item['id'] is! String ||
              (item['id'] as String).isEmpty ||
              !ids.add(item['id'] as String) ||
              item['text'] is! String ||
              (item['text'] as String).length > 1000 ||
              item['date'] is! String ||
              DateTime.tryParse(item['date'] as String) == null) {
            throw const FormatException('note');
          }
          validated.add({
            'id': item['id'] as String,
            'text': item['text'] as String,
            'date': item['date'] as String,
          });
        }
        notes = validated;
        plantLevel = level;
        wateredDay = day;
        sticker = accessory as String;
      }
      loaded = true;
    } catch (_) {
      message = 'Chưa đọc được dữ liệu kỹ năng. Không ghi đè kho cũ.';
    } finally {
      _loading = false;
      changed();
    }
  }

  void propose(String text, {double? confidence}) {
    if (busy || !loaded || disposed) return;
    sleeping = false;
    transcript = text.trim();
    pending = RobotSkillRegistry.parse(text, confidence: confidence);
    effect = 'idle';
    message =
        pending == null
            ? 'Chưa hiểu chắc ý bạn. Chưa thực hiện gì. Sửa câu hoặc chủ động gửi chữ này tới trợ lý.'
            : pending!.skill == RobotSkill.unsupported
            ? pending!.value
            : 'Đã nhận lệnh. Kiểm tra nội dung rồi bấm Thực hiện.';
    if (pending?.skill == RobotSkill.unsupported) pending = null;
    changed();
  }

  Future<void> saveData({
    List<Map<String, String>>? newNotes,
    int? level,
    String? day,
    String? accessory,
  }) {
    // Serialize writes; visible state is updated only after native atomic save.
    final next = _saveTail.then((_) async {
      final n = newNotes ?? notes;
      final l = level ?? plantLevel;
      final d = day ?? wateredDay;
      final a = accessory ?? sticker;
      if (n.length > 100) throw StateError('full');
      final saved = await platform.call(
        'save',
        jsonEncode({
          'schema': 1,
          'notes': n,
          'plantLevel': l,
          'wateredDay': d,
          'sticker': a,
        }),
      );
      if (saved != true) throw StateError('save not acknowledged');
      notes = n;
      plantLevel = l;
      wateredDay = d;
      sticker = a;
    });
    _saveTail = next.catchError((Object _) {});
    return next;
  }

  Future<void> deleteNote(String id) async {
    if (busy || !loaded) return;
    if (!notes.any((n) => n['id'] == id)) return;
    _operation = true;
    _refreshBusy();
    changed();
    final g = ++_generation;
    try {
      await saveData(newNotes: notes.where((n) => n['id'] != id).toList());
      if (!disposed && g == _generation) {
        message = 'Đã xóa ghi chú khỏi thiết bị.';
      }
    } catch (_) {
      if (!disposed && g == _generation) message = 'Chưa xóa được ghi chú.';
    } finally {
      _operation = false;
      _refreshBusy();
      changed();
    }
  }

  Future<void> execute() async {
    final command = pending;
    if (!canExecute || command == null) return;
    pending = null;
    _operation = true;
    _refreshBusy();
    sleeping = false;
    final g = ++_generation;
    bool current() => !disposed && g == _generation;
    changed();
    try {
      String reply;
      switch (command.skill) {
        case RobotSkill.greeting:
          effect = 'happy';
          reply = 'Chào bạn! Mình ở đây.';
        case RobotSkill.time:
          final d = now();
          reply = 'Bây giờ là ${d.hour} giờ ${d.minute} phút.';
        case RobotSkill.date:
          final d = now();
          final day = d.weekday == 7 ? 'Chủ nhật' : 'Thứ ${d.weekday + 1}';
          reply = '$day, ngày ${d.day} tháng ${d.month} năm ${d.year}.';
        case RobotSkill.battery:
          final v = await platform.call('battery');
          reply =
              v is int && v >= 0 && v <= 100
                  ? 'Pin điện thoại còn $v phần trăm.'
                  : 'Chưa đọc được mức pin.';
        case RobotSkill.volumeUp:
        case RobotSkill.volumeDown:
        case RobotSkill.mute:
          final action =
              command.skill == RobotSkill.volumeUp
                  ? 'up'
                  : command.skill == RobotSkill.volumeDown
                  ? 'down'
                  : 'mute';
          final v = await platform.call('volume', action);
          reply =
              v is int && v >= 0 && v <= 100
                  ? 'Âm lượng media hiện tại: $v%.'
                  : 'Chưa xác nhận thay đổi âm lượng.';
        case RobotSkill.sleep:
        case RobotSkill.lowEnergy:
          if (await platform.call('stop') != true) {
            throw StateError('stop not acknowledged');
          }
          if (!current()) return;
          stopwatch.stop();
          _ticker?.cancel();
          _ticker = null;
          stepsActive = false;
          sleeping = true;
          effect = 'sleep';
          reply =
              'Đang nghỉ. Mic và âm thanh kỹ năng đã dừng. Chạm nút Thức dậy để tiếp tục.';
        case RobotSkill.timer:
          reply = await handoff(
            'timer',
            command.number,
            'Đã mở Đồng hồ với thời lượng ${command.number} giây. Hãy kiểm tra và bắt đầu tại đó.',
          );
        case RobotSkill.alarm:
          reply = await handoff(
            'alarm',
            {'hour': command.number, 'minute': command.minute},
            'Đã chuyển giờ ${command.number.toString().padLeft(2, '0')}:${command.minute.toString().padLeft(2, '0')} tới Đồng hồ. Kiểm tra lần báo thức kế tiếp tại đó.',
          );
        case RobotSkill.stopwatchStart:
          stopwatch.start();
          _ticker ??= Timer.periodic(
            const Duration(milliseconds: 250),
            (_) => changed(),
          );
          effect = 'stopwatch';
          reply = 'Đồng hồ bấm giờ đang chạy trong phiên này.';
        case RobotSkill.stopwatchPause:
          stopwatch.stop();
          _ticker?.cancel();
          _ticker = null;
          effect = 'stopwatch';
          reply = 'Đã tạm dừng bấm giờ.';
        case RobotSkill.stopwatchReset:
          stopwatch.reset();
          effect = 'stopwatch';
          reply = 'Đã đặt lại bấm giờ.';
        case RobotSkill.noteAdd:
          if (command.number != 1 || command.value.trim().isEmpty) {
            reply =
                'Nhập hoặc nói “Ghi chú: nội dung cần nhớ”, rồi xác nhận lưu.';
          } else {
            await saveData(
              newNotes: [
                ...notes,
                {
                  'id':
                      '${now().microsecondsSinceEpoch}-${random.nextInt(1000000)}',
                  'text': command.value,
                  'date': now().toIso8601String(),
                },
              ],
            );
            reply = 'Đã lưu ghi chú trên thiết bị.';
          }
          if (!current()) return;
          effect = 'notes';
        case RobotSkill.notes:
          effect = 'notes';
          reply = 'Có ${notes.length} ghi chú lưu tại máy.';
        case RobotSkill.plantSeed:
          if (plantLevel == 0) {
            await saveData(
              level: 1,
              day: now().toIso8601String().substring(0, 10),
            );
          }
          if (!current()) return;
          effect = 'plant';
          reply = 'Cây ảo của bạn đang ở mức $plantLevel/10.';
        case RobotSkill.plantWater:
          final today = now().toIso8601String().substring(0, 10);
          if (plantLevel == 0) {
            reply = 'Bạn chưa gieo hạt. Hãy nói “trồng cây”.';
          } else if (wateredDay == today) {
            reply = 'Hôm nay đã chăm cây rồi. Ngày mai mình tưới tiếp nhé.';
          } else {
            await saveData(level: min(10, plantLevel + 1), day: today);
            reply = 'Đã tưới cây. Mức phát triển $plantLevel/10.';
          }
          effect = 'plant';
        case RobotSkill.plantStatus:
          effect = 'plant';
          reply =
              plantLevel == 0
                  ? 'Bạn chưa trồng cây.'
                  : 'Cây mức $plantLevel/10. Lần chăm gần nhất: $wateredDay.';
        case RobotSkill.dice:
          final n = random.nextInt(6) + 1;
          effect = 'dice:$n';
          reply = 'Xúc xắc ra $n.';
        case RobotSkill.fruit:
          final fruit = ['táo', 'cam', 'dâu', 'nho'][random.nextInt(4)];
          effect = 'fruit';
          reply = 'Trái cây may mắn: $fruit. Chơi vui, không có tiền thưởng.';
        case RobotSkill.rockPaperScissors:
          effect = 'rps';
          reply = 'Chọn kéo, búa hoặc bao bên dưới.';
        case RobotSkill.breathe:
          effect = 'breathe';
          reply =
              'Hít vào chậm, thở ra nhẹ. Theo vòng tròn nếu thấy thoải mái; dừng bất cứ lúc nào.';
        case RobotSkill.dance:
          effect = 'dance';
          reply = 'Robot nhảy trên màn hình! Không có chuyển động cơ khí.';
        case RobotSkill.melody:
          effect = 'music';
          final accepted = await platform.call('melody');
          reply =
              accepted == true
                  ? 'Đã bắt đầu giai điệu robot tổng hợp.'
                  : 'Chưa phát được giai điệu.';
        case RobotSkill.animal:
          effect = 'cat';
          reply = 'Meo meo! Đây là màn đóng vai mèo.';
        case RobotSkill.trick:
          effect = ['happy', 'surprise', 'sparkle'][random.nextInt(3)];
          reply = 'Một biểu cảm bất ngờ cho bạn!';
        case RobotSkill.food:
          effect = 'food';
          reply = 'Đến giờ ăn của robot rồi!';
        case RobotSkill.sticker:
          await saveData(accessory: 'glasses');
          if (!current()) return;
          effect = 'happy';
          reply = 'Đã đeo kính cho robot ở màn kỹ năng.';
        case RobotSkill.clearSticker:
          await saveData(accessory: '');
          reply = 'Đã tháo kính.';
        case RobotSkill.holiday:
          effect = 'holiday';
          reply = 'Chúc bạn một ngày lễ thật vui!';
        case RobotSkill.light:
          effect = 'light:${command.value.isEmpty ? 'trang' : command.value}';
          reply =
              'Đã bật màu trên màn hình. Không điều khiển đèn hay đế bên ngoài.';
        case RobotSkill.lightOff:
          effect = 'idle';
          reply = 'Đã tắt đèn màn hình kỹ năng.';
        case RobotSkill.surprised:
          effect = 'surprise';
          reply = 'Ôi, bạn làm mình bất ngờ!';
        case RobotSkill.sparkle:
          effect = 'sparkle';
          reply = 'Một vầng sáng nhỏ, không chớp nhanh.';
        case RobotSkill.camera:
          reply = await handoff(
            'camera',
            null,
            'Đã mở Camera. Bạn tự bấm chụp; RobotAI chưa nhận hoặc lưu ảnh.',
          );
        case RobotSkill.photos:
          reply = await handoff(
            'photos',
            null,
            'Đã mở thư viện hệ thống. RobotAI không đọc nội dung ảnh.',
          );
        case RobotSkill.music:
          reply = await handoff(
            'music',
            null,
            'Đã yêu cầu mở ứng dụng nhạc. Chưa xác nhận nhạc đã phát.',
          );
        case RobotSkill.stepsStart:
          if (stepsActive) {
            reply = 'Đang đếm bước trong phiên này.';
            break;
          }
          final ok = await platform.call('stepsStart');
          if (!current()) return;
          stepsActive = ok == true;
          effect = stepsActive ? 'steps' : 'idle';
          reply =
              ok == true
                  ? 'Đang đếm bước trong màn kỹ năng; rời màn hoặc khóa máy sẽ dừng.'
                  : 'Không có cảm biến hoặc chưa cấp quyền hoạt động thể chất.';
        case RobotSkill.stepsStop:
          if (await platform.call('stepsStop') != true) {
            throw StateError('stop steps not acknowledged');
          }
          if (!current()) return;
          stepsActive = false;
          effect = 'idle';
          reply = 'Đã dừng cảm biến bước chân.';
        case RobotSkill.maps:
          reply = await handoff(
            'maps',
            command.value,
            'Đã mở bản đồ tìm “${command.value}”. Chưa bắt đầu dẫn đường.',
          );
        case RobotSkill.weather:
          reply =
              'Chưa có nguồn thời tiết trực tiếp trong app. Bạn có thể gửi câu hỏi cho trợ lý, nhưng câu trả lời cần nguồn dữ liệu hiện thời.';
        case RobotSkill.chat:
          reply =
              'Nhập câu hỏi rồi bấm Hỏi trợ lý qua mạng. Chỉ chữ sẽ được gửi; không có thao tác thiết bị do AI tự thực hiện.';
        case RobotSkill.updates:
          reply = await handoff(
            'updates',
            null,
            'Đã mở trang bản phát hành. Không tải hay cài APK tự động.',
          );
        case RobotSkill.unsupported:
          reply = command.value;
      }
      if (!disposed && g == _generation) {
        message = reply;
        status = 'Đã xử lý';
      }
    } catch (_) {
      if (!disposed && g == _generation) {
        message =
            'Chưa thực hiện được. Không có xác nhận thành công; thử lại khi ứng dụng sẵn sàng.';
        status = 'Chưa hoàn tất';
      }
    } finally {
      _operation = false;
      _refreshBusy();
      changed();
    }
  }

  Future<String> handoff(String method, Object? args, String success) async =>
      await platform.call(method, args) == true
          ? success
          : 'Không tìm thấy ứng dụng hỗ trợ hoặc chưa mở được. Chưa thực hiện thao tác.';

  void playRps(int player) {
    if (player < 0 || player > 2 || effect != 'rps' || busy) return;
    final robot = random.nextInt(3), names = ['Kéo', 'Búa', 'Bao'];
    final result =
        player == robot
            ? 'Hòa'
            : ((player - robot + 3) % 3 == 1 ? 'Bạn thắng' : 'Robot thắng');
    message = '${names[player]} / ${names[robot]}: $result.';
    changed();
  }

  void wake() {
    sleeping = false;
    effect = 'idle';
    message = 'Mic vẫn tắt. Chọn lệnh hoặc bấm Nói lệnh.';
    changed();
  }

  Future<void> stop() async {
    ++_generation;
    pending = null;
    effect = 'idle';
    sleeping = false;
    stepsActive = false;
    _stopping++;
    _refreshBusy();
    _ticker?.cancel();
    _ticker = null;
    stopwatch.stop();
    message = 'Đã yêu cầu dừng kỹ năng.';
    changed();
    try {
      await platform.call('stop');
    } catch (_) {
    } finally {
      _stopping--;
      _refreshBusy();
      changed();
    }
  }

  @override
  void dispose() {
    disposed = true;
    stepsActive = false;
    ++_generation;
    _ticker?.cancel();
    stopwatch.stop();
    unawaited(platform.call('stop').catchError((Object _) => null));
    super.dispose();
  }
}
