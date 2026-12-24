/// Conservative local commands: a full utterance must match, never a substring.
/// Unrecognized/multi-intent/negated utterances have no effects.
enum RobotSkill {
  greeting,
  time,
  date,
  battery,
  volumeUp,
  volumeDown,
  mute,
  sleep,
  lowEnergy,
  timer,
  alarm,
  stopwatchStart,
  stopwatchPause,
  stopwatchReset,
  noteAdd,
  notes,
  plantSeed,
  plantWater,
  plantStatus,
  dice,
  fruit,
  rockPaperScissors,
  breathe,
  dance,
  animal,
  trick,
  food,
  sticker,
  clearSticker,
  holiday,
  light,
  lightOff,
  surprised,
  sparkle,
  camera,
  photos,
  music,
  stepsStart,
  stepsStop,
  maps,
  weather,
  chat,
  updates,
  unsupported,
}

class SkillIntent {
  const SkillIntent(
    this.skill, {
    this.value = '',
    this.number = 0,
    this.minute = 0,
  });
  final RobotSkill skill;
  final String value;
  final int number, minute;
}

class SkillExample {
  const SkillExample(this.title, this.phrase, this.group, this.note);
  final String title, phrase, group, note;
}

class RobotSkillRegistry {
  static String normalize(String input) {
    var text = input.toLowerCase().trim();
    const groups = {
      'a': 'àáạảãâầấậẩẫăằắặẳẵ',
      'e': 'èéẹẻẽêềếệểễ',
      'i': 'ìíịỉĩ',
      'o': 'òóọỏõôồốộổỗơờớợởỡ',
      'u': 'ùúụủũưừứựửữ',
      'y': 'ỳýỵỷỹ',
      'd': 'đ',
    };
    groups.forEach((ascii, chars) {
      for (final ch in chars.split('')) {
        text = text.replaceAll(ch, ascii);
      }
    });
    return text
        .replaceAll(RegExp(r'[\u0300-\u036f]'), '')
        .replaceAll(RegExp(r'[.!?,;:]+$'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static final _exact = <RobotSkill, List<String>>{
    RobotSkill.greeting: [
      'xin chao',
      'chao robot',
      'chao buoi sang',
      'chao buoi chieu',
      'chao buoi toi',
      'chuc ngu ngon',
      'rat vui duoc gap ban',
      'hello',
      'say hello',
      'nice to meet you',
      'good morning',
      'good afternoon',
      'good evening',
      'good night',
    ],
    RobotSkill.time: [
      'may gio roi',
      'bay gio la may gio',
      'what is the time',
      'what s the time',
      'what’s the time',
    ],
    RobotSkill.date: [
      'hom nay ngay may',
      'hom nay thu may',
      'what is the date today',
      'what date is it today',
      'what day is it today',
    ],
    RobotSkill.battery: [
      'pin con bao nhieu',
      'kiem tra pin',
      'bao pin',
      'battery level',
    ],
    RobotSkill.volumeUp: [
      'tang am luong',
      'tang tieng',
      'to hon',
      'bat lon len',
      'volume high',
    ],
    RobotSkill.volumeDown: [
      'giam am luong',
      'nho hon',
      'giam tieng',
      'volume low',
    ],
    RobotSkill.mute: ['tat tieng', 'im lang', 'be quiet', 'volume mute'],
    RobotSkill.sleep: ['nghi di', 'di ngu', 'go to sleep'],
    RobotSkill.lowEnergy: ['che do tiet kiem pin', 'low energy mode'],
    RobotSkill.stopwatchStart: [
      'bat bam gio',
      'bat dong ho bam gio',
      'stopwatch',
      'stopwatch game',
    ],
    RobotSkill.stopwatchPause: ['dung bam gio', 'tam dung bam gio'],
    RobotSkill.stopwatchReset: ['dat lai bam gio'],
    RobotSkill.notes: ['xem ghi chu', 'danh sach ghi chu'],
    RobotSkill.noteAdd: [
      'ghi lai y tuong',
      'them ghi chu',
      'take a note',
      'record my inspiration',
      'i have an idea',
    ],
    RobotSkill.plantSeed: ['trong cay', 'gieo hat', 'plant a seed'],
    RobotSkill.plantWater: [
      'tuoi cay',
      'cham cay',
      'water the plant',
      'take care of the plant',
    ],
    RobotSkill.plantStatus: [
      'cay cua minh the nao',
      'xem cay',
      'how is our plant now',
    ],
    RobotSkill.dice: ['tung xuc xac', 'do xuc xac', 'roll a dice'],
    RobotSkill.fruit: ['trai cay may man', 'lucky fruit'],
    RobotSkill.rockPaperScissors: ['keo bua bao', 'rock paper scissors'],
    RobotSkill.breathe: [
      'hit tho sau',
      'giup minh binh tinh',
      'deep breath',
      'help me calm down',
    ],
    RobotSkill.dance: [
      'nhay di',
      'nhay mot dieu',
      'let’s dance',
      'lets dance',
      'show me some moves',
    ],
    RobotSkill.animal: [
      'tieng dong vat',
      'gia tieng meo',
      'animal sounds',
      'animal show',
      'play animal',
    ],
    RobotSkill.trick: [
      'bieu dien ao thuat',
      'lam tro vui',
      'little tricks',
      'play a trick',
    ],
    RobotSkill.food: ['an thoi', 'get ready for food'],
    RobotSkill.sticker: [
      'deo kinh',
      'doi dien mao',
      'them sticker',
      'doi sticker',
      'change look',
      'add a sticker',
      'change the sticker',
    ],
    RobotSkill.clearSticker: [
      'thao kinh',
      'bo sticker',
      'take off glasses',
      'remove the sticker',
    ],
    RobotSkill.holiday: [
      'giang sinh vui ve',
      'chuc mung nam moi',
      'merry christmas',
      'happy new year',
      'happy halloween',
      'happy thanksgiving',
      'happy easter',
    ],
    RobotSkill.light: ['bat den', 'turn on the light'],
    RobotSkill.lightOff: ['tat den', 'turn off the light'],
    RobotSkill.surprised: [
      'gio tay len',
      'dung yen',
      'hands up',
      'dont move',
      'don’t move',
    ],
    RobotSkill.sparkle: [
      'qua cau dien',
      'electric ball',
      'lightning ball',
      'feel my power',
    ],
    RobotSkill.camera: ['chup anh', 'take a photo'],
    RobotSkill.photos: ['xem anh', 'show photos'],
    RobotSkill.music: ['mo nhac', 'nghe nhac', 'listen to music'],
    RobotSkill.stepsStart: [
      'bat dem buoc chan',
      'bat dau chay bo',
      'lets start running',
      'let’s start running',
      'let’s go running',
    ],
    RobotSkill.stepsStop: ['dung dem buoc chan'],
    RobotSkill.weather: [
      'thoi tiet the nao',
      'what’s the weather',
      'what is the weather',
    ],
    RobotSkill.chat: [
      'tro chuyen',
      'noi chuyen voi minh',
      'let’s talk',
      'let’s chat',
    ],
    RobotSkill.updates: ['kiem tra cap nhat', 'check update', 'start update'],
  };

  // Conservative Vietnamese spoken integers, bounded to 1..99.
  static int? _spokenNumber(String text) {
    const digits = {
      'mot': 1,
      'hai': 2,
      'ba': 3,
      'bon': 4,
      'tu': 4,
      'nam': 5,
      'lam': 5,
      'sau': 6,
      'bay': 7,
      'tam': 8,
      'chin': 9,
    };
    if (text == 'muoi') return 10;
    if (digits.containsKey(text) && text != 'lam' && text != 'tu') {
      return digits[text];
    }
    final parts = text.split(' ');
    if (parts.length == 2 && parts.first == 'muoi') {
      final unit = digits[parts.last];
      if (unit != null && parts.last != 'nam') return 10 + unit;
    }
    if ((parts.length == 2 || parts.length == 3) && parts[1] == 'muoi') {
      final tens = digits[parts.first];
      if (tens == null || tens < 2 || ['lam', 'tu'].contains(parts.first)) {
        return null;
      }
      if (parts.length == 2) return tens * 10;
      final unit = digits[parts.last];
      if (unit != null && parts.last != 'nam') return tens * 10 + unit;
    }
    return null;
  }

  static SkillIntent? parse(String input, {double? confidence}) {
    if (input.trim().isEmpty || input.length > 1500) return null;
    if (confidence != null &&
        (!confidence.isFinite || confidence < .80 || confidence > 1)) {
      return null;
    }
    // Strip wake prefix in the raw input as well as normalized text.
    var raw = input.trim();
    final prefix = RegExp(
      r'^\S+\s+[^\s,!.]+(?:\s*[,!.]\s*|\s+)',
      caseSensitive: false,
    ).firstMatch(raw);
    if (prefix != null &&
        ['robot oi', 'hey robot'].contains(normalize(prefix[0]!))) {
      raw = raw.substring(prefix.end).trimLeft();
    }
    final n = normalize(raw);
    for (final e in _exact.entries) {
      if (e.value.contains(n)) return SkillIntent(e.key);
    }
    if (['hat mot bai', 'hop nhac', 'sing a song', 'music box'].contains(n)) {
      return const SkillIntent(
        RobotSkill.unsupported,
        value:
            'Chưa hỗ trợ hát hoặc hộp nhạc. Bạn có thể nói “Mở nhạc” để mở ứng dụng nhạc.',
      );
    }
    // Original spelling is retained as data, never interpolated into code/URIs.
    final rawNote = RegExp(
      r'^(?:ghi chú|ghi chu|lưu ý tưởng|luu y tuong|note)(?:\s*:\s*|\s+)(.+)$',
      caseSensitive: false,
      dotAll: true,
    ).firstMatch(raw);
    if (rawNote != null &&
        rawNote[1]!.trim().isNotEmpty &&
        rawNote[1]!.trim() != ':' &&
        rawNote[1]!.trim().length <= 1000) {
      return SkillIntent(
        RobotSkill.noteAdd,
        value: rawNote[1]!.trim(),
        number: 1,
      );
    }
    final timer = RegExp(
      r'^(?:hen gio|dat hen gio|set a timer for) (\d{1,6}|[a-z ]{1,24}) (giay|phut|gio|seconds?|minutes?|hours?)$',
    ).firstMatch(n);
    if (timer != null) {
      final amount = int.tryParse(timer[1]!) ?? _spokenNumber(timer[1]!);
      if (amount == null) return null;
      final unit = timer[2]!;
      final seconds =
          amount *
          (['phut', 'minute', 'minutes'].contains(unit)
              ? 60
              : ['gio', 'hour', 'hours'].contains(unit)
              ? 3600
              : 1);
      if (seconds > 0 && seconds <= 86400) {
        return SkillIntent(RobotSkill.timer, number: seconds);
      }
      return const SkillIntent(
        RobotSkill.unsupported,
        value: 'Hẹn giờ chỉ nhận từ 1 giây đến 24 giờ.',
      );
    }
    final alarm = RegExp(
      r'^(?:bao thuc|dat bao thuc) (\d{1,2}):(\d{2})$',
    ).firstMatch(n);
    if (alarm != null) {
      final h = int.parse(alarm[1]!), m = int.parse(alarm[2]!);
      if (h <= 23 && m <= 59) {
        return SkillIntent(RobotSkill.alarm, number: h, minute: m);
      }
      return const SkillIntent(
        RobotSkill.unsupported,
        value: 'Nhập giờ báo thức theo định dạng 24 giờ, ví dụ 07:30.',
      );
    }
    final map = RegExp(
      r'^(?:tim tren ban do|chi duong den|find on map)\s+(.+)$',
    ).firstMatch(n);
    if (map != null &&
        map[1]!.length <= 160 &&
        !RegExp(r'[:/\\<>]').hasMatch(map[1]!)) {
      // Use the original tail for diacritics, avoiding ambiguity in place names.
      final tail = raw
          .split(RegExp(r'\s+'))
          .skip(n.startsWith('tim tren ban do') ? 4 : 3)
          .join(' ');
      if (tail.isNotEmpty && tail.length <= 160) {
        return SkillIntent(RobotSkill.maps, value: tail);
      }
    }
    final light = RegExp(
      r'^(?:den mau|bat den mau) (do|xanh|vang|tim|hong|trang)$',
    ).firstMatch(n);
    if (light != null) return SkillIntent(RobotSkill.light, value: light[1]!);
    if (['tat nguon', 'power off'].contains(n)) {
      return const SkillIntent(
        RobotSkill.unsupported,
        value:
            'Ứng dụng không có quyền tắt nguồn điện thoại. Bạn có thể nói “nghỉ đi”.',
      );
    }
    if ([
      'quay trai',
      'quay phai',
      'quay vong',
      'turn left',
      'turn right',
      'turn around',
      'power the base',
      'reverse power supply',
      'add new friend',
    ].contains(n)) {
      return const SkillIntent(
        RobotSkill.unsupported,
        value:
            'Lệnh này cần phần cứng robot hoặc giao thức thiết bị khác; điện thoại chưa hỗ trợ.',
      );
    }
    if ([
      'ban thay gi',
      'day la gi',
      'what can you see',
      'what’s this',
      'do you know me',
      'look at me',
      'ban co biet toi la ai',
    ].contains(n)) {
      return const SkillIntent(
        RobotSkill.unsupported,
        value:
            'Chưa có mô hình nhận vật thể/khuôn mặt được kiểm chứng. Không tự mở camera hoặc gửi ảnh.',
      );
    }
    return null;
  }

  static const examples = [
    SkillExample(
      'Chào hỏi',
      'Chào buổi sáng',
      'Hằng ngày',
      'Lời chào + biểu cảm tại máy',
    ),
    SkillExample(
      'Giờ',
      'Mấy giờ rồi',
      'Hằng ngày',
      'Giờ địa phương của điện thoại',
    ),
    SkillExample('Ngày', 'Hôm nay thứ mấy', 'Hằng ngày', 'Ngày và thứ tại máy'),
    SkillExample('Pin', 'Pin còn bao nhiêu', 'Hằng ngày', 'Đọc BatteryManager'),
    SkillExample(
      'Âm lượng',
      'Tăng âm lượng',
      'Thiết bị',
      'Điều chỉnh âm lượng media, cần xác nhận',
    ),
    SkillExample(
      'Giảm âm',
      'Giảm âm lượng',
      'Thiết bị',
      'Mỗi lần một mức, không đổi chuông',
    ),
    SkillExample('Im lặng', 'Tắt tiếng', 'Thiết bị', 'Tắt media sau xác nhận'),
    SkillExample(
      'Nghỉ',
      'Nghỉ đi',
      'Hằng ngày',
      'Dừng âm thanh, màn tối; không tắt điện thoại',
    ),
    SkillExample(
      'Tiết kiệm',
      'Chế độ tiết kiệm pin',
      'Hằng ngày',
      'Màn tĩnh, mic tắt; không thay chế độ nguồn hệ thống',
    ),
    SkillExample(
      'Hẹn giờ',
      'Hẹn giờ 10 giây',
      'Tiện ích',
      'Mở Clock để người dùng kiểm tra, không tự tuyên bố đã đặt',
    ),
    SkillExample(
      'Báo thức',
      'Báo thức 07:30',
      'Tiện ích',
      'Gửi giờ 24h tới Clock; không là lịch theo ngày',
    ),
    SkillExample(
      'Bấm giờ',
      'Bật bấm giờ',
      'Tiện ích',
      'Đo thời gian trôi, tạm dừng, đặt lại',
    ),
    SkillExample(
      'Ghi chú',
      'Ghi chú: Mai mua sữa',
      'Tiện ích',
      'Lưu tại máy sau xác nhận; không tự đồng bộ',
    ),
    SkillExample(
      'Ghi chú đã lưu',
      'Xem ghi chú',
      'Tiện ích',
      'Tìm nội dung không phân biệt dấu',
    ),
    SkillExample(
      'Gieo hạt',
      'Trồng cây',
      'Bạn đồng hành',
      'Cây ảo lưu trên thiết bị',
    ),
    SkillExample(
      'Tưới cây',
      'Tưới cây',
      'Bạn đồng hành',
      'Tối đa một lần tăng trưởng mỗi ngày',
    ),
    SkillExample(
      'Xem cây',
      'Xem cây',
      'Bạn đồng hành',
      'Hiển thị ngày chăm sóc và cấp phát triển',
    ),
    SkillExample(
      'Xúc xắc',
      'Tung xúc xắc',
      'Trò vui',
      'Số ngẫu nhiên 1–6, không cá cược',
    ),
    SkillExample(
      'Trái cây',
      'Trái cây may mắn',
      'Trò vui',
      'Kết quả ngẫu nhiên, không tiền thưởng',
    ),
    SkillExample(
      'Kéo búa bao',
      'Kéo búa bao',
      'Trò vui',
      'Chọn tay rồi chơi một lượt',
    ),
    SkillExample(
      'Thở chậm',
      'Hít thở sâu',
      'Bạn đồng hành',
      'Nhịp hình ảnh nhẹ, có nút dừng',
    ),
    SkillExample(
      'Nhảy',
      'Nhảy đi',
      'Bạn đồng hành',
      'Mặt robot chuyển động không nhạc trên màn hình, không motor',
    ),

    SkillExample(
      'Động vật',
      'Tiếng động vật',
      'Bạn đồng hành',
      'Thẻ biểu cảm và lời mô phỏng bằng TTS',
    ),
    SkillExample(
      'Trò vui',
      'Làm trò vui',
      'Bạn đồng hành',
      'Biểu cảm ngẫu nhiên',
    ),
    SkillExample('Đến bữa', 'Ăn thôi', 'Bạn đồng hành', 'Hoạt cảnh ăn vui'),
    SkillExample(
      'Kính',
      'Đeo kính',
      'Bạn đồng hành',
      'Phụ kiện của màn kỹ năng, có lưu',
    ),
    SkillExample(
      'Bỏ kính',
      'Tháo kính',
      'Bạn đồng hành',
      'Bỏ phụ kiện màn kỹ năng',
    ),
    SkillExample(
      'Ngày lễ',
      'Chúc mừng năm mới',
      'Bạn đồng hành',
      'Lời chúc và biểu cảm nguyên bản',
    ),
    SkillExample(
      'Đèn màn hình',
      'Đèn màu tím',
      'Thiết bị',
      'Màu hiển thị; không điều khiển đế AIBI',
    ),
    SkillExample('Tắt đèn', 'Tắt đèn', 'Thiết bị', 'Trở về mặt robot'),
    SkillExample(
      'Ngạc nhiên',
      'Giơ tay lên',
      'Bạn đồng hành',
      'Biểu cảm vui, không vũ khí',
    ),
    SkillExample(
      'Tia sáng',
      'Quả cầu điện',
      'Bạn đồng hành',
      'Vầng sáng chậm, không nhấp nháy nhanh',
    ),
    SkillExample(
      'Camera',
      'Chụp ảnh',
      'Thiết bị',
      'Chuyển sang app Camera; chưa khẳng định ảnh đã được chụp',
    ),
    SkillExample(
      'Ảnh',
      'Xem ảnh',
      'Thiết bị',
      'Mở trình chọn ảnh hệ thống, không đọc ảnh',
    ),
    SkillExample(
      'Nhạc',
      'Mở nhạc',
      'Thiết bị',
      'Mở ứng dụng nhạc; không điều khiển Spotify',
    ),
    SkillExample(
      'Bước chân',
      'Bật đếm bước chân',
      'Tiện ích',
      'Sensor đếm bước trong phiên màn kỹ năng, cần quyền',
    ),
    SkillExample(
      'Dừng bước',
      'Dừng đếm bước chân',
      'Tiện ích',
      'Dừng cảm biến',
    ),
    SkillExample(
      'Bản đồ',
      'Tìm trên bản đồ Hồ Hoàn Kiếm',
      'Tiện ích',
      'Mở tìm địa điểm; không tuyên bố đã bắt đầu dẫn đường',
    ),
    SkillExample(
      'Thời tiết',
      'Thời tiết thế nào',
      'Cloud',
      'Cần hỏi trợ lý có dữ liệu thời tiết; không giả kết quả',
    ),
    SkillExample(
      'Trò chuyện',
      'Trò chuyện',
      'Cloud',
      'Hỏi máy chủ đã cấu hình, chỉ gửi chữ khi bạn bấm',
    ),
    SkillExample(
      'Cập nhật',
      'Kiểm tra cập nhật',
      'Thiết bị',
      'Mở trang bản phát hành; không tải/cài APK tự động',
    ),
  ];
}
