import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import '../design/robot_ui.dart';
import '../models/robot_skill_registry.dart';
import '../models/voice_preferences.dart';
import '../providers/config_provider.dart';
import '../services/robot_skill_controller.dart';
import '../services/xiaozhi_service.dart';
import '../services/robot_skill_text_audio.dart';
import '../utils/audio_util.dart';

class RobotSkillsScreen extends StatefulWidget {
  const RobotSkillsScreen({super.key, this.controller});
  final RobotSkillController? controller;
  @override
  State<RobotSkillsScreen> createState() => _RobotSkillsScreenState();
}

class _RobotSkillsScreenState extends State<RobotSkillsScreen>
    with WidgetsBindingObserver {
  late final controller = widget.controller ?? RobotSkillController();
  final input = TextEditingController();
  final preferences = VoicePreferences();
  bool listening = false, working = false, stopping = false, foreground = true;
  int generation = 0, steps = 0;
  String? info;
  bool permissionSettings = false;
  XiaozhiService? cloud;
  Object? _captureOwner;
  bool lease = false;
  Future<void> stopNative() async {
    final owner = _captureOwner;
    try {
      final safe = await controller.platform.call('stop');
      if (safe == true && owner != null) {
        AudioUtil.releaseExternalCapture(owner);
        if (identical(_captureOwner, owner)) {
          _captureOwner = null;
          lease = false;
        }
      }
    } catch (_) {
      /* Keep reservation if native release is uncertain. */
    }
  }

  void invalidatePending() {
    if (mounted && info != null && !working) setState(() => info = null);
    if (controller.pending != null) {
      controller.pending = null;
      controller.changed();
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    controller.addListener(changed);
    input.addListener(invalidatePending);
    unawaited(controller.load());
    unawaited(
      preferences
          .load()
          .then((_) {
            if (mounted) setState(() {});
          })
          .catchError((Object _) {}),
    );
    if (widget.controller == null) {
      AndroidRobotSkillPlatform.channel.setMethodCallHandler((call) async {
        if (!mounted || !foreground) return;
        if (call.method == 'steps' && call.arguments is int) {
          setState(() => steps = call.arguments as int);
        }
        if (call.method == 'listening' && working) {
          setState(() {
            listening = true;
            info = 'Đang nghe tại máy…';
          });
        }
      });
    }
  }

  void changed() {
    if (mounted) setState(() {});
  }

  bool get busy => working || stopping || controller.busy;
  bool get live => mounted && foreground;

  Future<void> listen() async {
    if (busy || !controller.loaded || !foreground) return;
    if (lease || _captureOwner != null) {
      setState(
        () =>
            info =
                "Mic chưa được xác nhận đã dừng. Bấm Dừng kỹ năng trước khi thử lại.",
      );
      return;
    }
    controller.pending = null;
    controller.changed();
    permissionSettings = false;
    final g = ++generation;
    setState(() {
      working = true;
      info = 'Kiểm tra nhận giọng offline tiếng Việt…';
    });
    try {
      final status = await Permission.microphone.status;
      if (!live || g != generation) return;
      if (!status.isGranted) {
        if (status.isPermanentlyDenied || status.isRestricted) {
          setState(() {
            permissionSettings = true;
            info =
                'Quyền mic đang bị chặn. Mở Cài đặt Android để kiểm tra; quay lại rồi bấm Nói lệnh, mic không tự bật.';
          });
          return;
        }
        final granted = await Permission.microphone.request();
        if (mounted) {
          setState(() {
            permissionSettings =
                granted.isPermanentlyDenied || granted.isRestricted;
            info =
                granted.isGranted
                    ? 'Đã cấp quyền. Bấm Nói lệnh lần nữa khi bạn sẵn sàng.'
                    : 'Chưa có quyền mic. Bạn vẫn có thể nhập lệnh; mở Cài đặt Android nếu quyền bị chặn.';
          });
        }
        return;
      }
      final captureOwner = Object();
      _captureOwner = captureOwner;
      try {
        await AudioUtil.reserveExternalCapture(captureOwner);
      } catch (_) {
        if (identical(_captureOwner, captureOwner)) _captureOwner = null;
        if (live && g == generation) {
          setState(
            () =>
                info =
                    'Mic đang được dùng hoặc chưa dừng an toàn. Hãy dừng cuộc trò chuyện trước.',
          );
        }
        return;
      }
      if (!live || g != generation) {
        AudioUtil.releaseExternalCapture(captureOwner);
        if (identical(_captureOwner, captureOwner)) _captureOwner = null;
        return;
      }
      lease = true;
      final value = await controller.platform.call('listen');
      if (value is Map && value['released'] == true) {
        AudioUtil.releaseExternalCapture(captureOwner);
        if (identical(_captureOwner, captureOwner)) {
          _captureOwner = null;
          lease = false;
        }
      }
      if (!live || g != generation) return;
      if (lease) {
        setState(
          () =>
              info =
                  'Chưa xác nhận mic đã dừng an toàn. Bấm Dừng kỹ năng; nếu vẫn lỗi, khởi động lại ứng dụng. Không thực thi câu vừa nhận.',
        );
        return;
      }
      if (value is Map &&
          value['state'] == 'result' &&
          value['text'] is String) {
        input.text = value['text'] as String;
        final confidence = value['confidence'];
        controller.propose(
          input.text,
          confidence: confidence is num ? confidence.toDouble() : null,
        );
        setState(
          () =>
              info =
                  confidence == null
                      ? 'Bộ nhận không cung cấp điểm tin cậy. Hãy kiểm tra câu chữ và xác nhận.'
                      : 'Đã nhận chữ tại máy; chưa thực thi.',
        );
      } else {
        setState(
          () =>
              info =
                  value is Map && value['state'] == 'no_offline_vi'
                      ? 'Thiết bị chưa xác nhận có bộ nhận tiếng Việt offline (cần Android 13+ và model đã cài). Không chuyển sang nhận giọng online; bạn vẫn có thể nhập lệnh.'
                      : 'Không nhận được câu rõ ràng hoặc lượt đã dừng. Chưa thực hiện gì.',
        );
      }
    } catch (_) {
      if (live && g == generation) {
        setState(
          () =>
              info =
                  'Chưa dùng được nhận giọng tại máy. Nhập lệnh để kiểm tra kỹ năng.',
        );
      }
    } finally {
      if (mounted && g == generation) {
        setState(() {
          working = false;
          listening = false;
        });
      }
    }
  }

  Future<void> halt() async {
    if (stopping) return;
    ++generation;
    final engine = cloud;
    cloud = null;
    if (mounted) {
      setState(() {
        stopping = true;
        working = false;
        listening = false;
      });
    }
    try {
      await stopNative();
      await controller.stop();
      await engine?.dispose();
    } finally {
      if (mounted) setState(() => stopping = false);
    }
  }

  Future<void> execute() async {
    if (busy || !foreground) return;
    final command = controller.pending;
    if (command == null) return;
    if (command.skill == RobotSkill.stepsStart) {
      final g = ++generation;
      setState(() => working = true);
      try {
        final status = await Permission.activityRecognition.status;
        if (!live ||
            g != generation ||
            !identical(command, controller.pending)) {
          return;
        }
        if (!status.isGranted) {
          if (status.isPermanentlyDenied || status.isRestricted) {
            if (mounted) {
              setState(() {
                permissionSettings = true;
                info =
                    'Quyền hoạt động thể chất bị chặn. Mở Cài đặt Android để kiểm tra.';
              });
            }
            return;
          }
          final grant = await Permission.activityRecognition.request();
          permissionSettings = grant.isPermanentlyDenied || grant.isRestricted;
          if (mounted) {
            setState(
              () =>
                  info =
                      'Sau khi cấp quyền hoạt động thể chất, phân tích lại câu lệnh rồi xác nhận.',
            );
          }
          return;
        }
        if (live && g == generation && identical(command, controller.pending)) {
          await controller.execute();
        }
      } finally {
        if (mounted && g == generation) setState(() => working = false);
      }
      return;
    }
    await controller.execute();
  }

  Future<void> speak() async {
    if (busy || !foreground) return;
    final g = ++generation;
    setState(() => working = true);
    try {
      final result = await controller.platform.call(
        'speak',
        controller.message,
      );
      if (live && g == generation) {
        setState(
          () =>
              info =
                  result == true
                      ? 'Đã xếp phản hồi cho giọng đọc tại máy.'
                      : 'Chưa có giọng đọc tiếng Việt offline sẵn sàng. Nội dung vẫn hiển thị trên màn hình.',
        );
      }
    } catch (_) {
      if (live) setState(() => info = 'Chưa phát được giọng đọc.');
    } finally {
      if (mounted && g == generation) setState(() => working = false);
    }
  }

  Future<void> askCloud() async {
    if (busy ||
        input.text.trim().isEmpty ||
        input.text.length > 1500 ||
        !foreground) {
      return;
    }
    final configs = context.read<ConfigProvider>();
    final profile =
        configs.xiaozhiConfigs
            .where((p) => p.id == configs.selectedVoiceHomeId)
            .firstOrNull;
    if (profile == null || configs.loadFailed) {
      setState(
        () => info = 'Chưa chọn hồ sơ máy chủ. Chọn trong Cài đặt trước.',
      );
      return;
    }
    final g = ++generation;
    setState(() {
      working = true;
      info =
          'Chỉ gửi câu chữ bạn đang thấy tới trợ lý đã chọn. Đang chờ phản hồi…';
    });
    final engine =
        cloud = XiaozhiService(
          websocketUrl: profile.websocketUrl,
          macAddress: profile.macAddress,
          token: profile.token,
          clientId: profile.clientId,
          audio: const RobotSkillTextOnlyAudio(),
          voiceDiagnosticsEnabled: false,
          retryDelays: const [],
        );
    try {
      await engine.connect();
      if (!live || g != generation) return;
      final text = await engine.sendTextMessage(input.text.trim());
      if (live && g == generation) {
        controller.pending = null;
        controller.message = text;
        controller.effect = 'idle';
        controller.changed();
        setState(
          () =>
              info =
                  'Phản hồi từ máy chủ. Không phân tích nội dung này thành lệnh thiết bị.',
        );
      }
    } catch (_) {
      if (live && g == generation) {
        setState(
          () =>
              info =
                  'Chưa nhận được trả lời. Không tự gửi lại hoặc thực hiện lệnh.',
        );
      }
    } finally {
      await engine.dispose();
      if (identical(cloud, engine)) cloud = null;
      if (mounted && g == generation) setState(() => working = false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (!foreground) unawaited(halt());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ++generation;
    if (widget.controller == null) {
      AndroidRobotSkillPlatform.channel.setMethodCallHandler(null);
    }
    final engine = cloud;
    cloud = null;
    unawaited(engine?.dispose() ?? Future.value());
    controller.removeListener(changed);
    unawaited(stopNative());
    if (widget.controller == null) controller.dispose();
    preferences.dispose();
    input.removeListener(invalidatePending);
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (controller.sleeping) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.bedtime_outlined,
                  color: Colors.white54,
                  size: 72,
                ),
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'Robot đang nghỉ • Mic tắt',
                    style: TextStyle(color: Colors.white70),
                  ),
                ),
                FilledButton(
                  onPressed: controller.wake,
                  child: const Text('Thức dậy'),
                ),
                TextButton(
                  onPressed: () => Navigator.maybePop(context),
                  child: const Text('Về Home'),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return RobotPage(
      title: 'Kỹ năng Robot',
      children: [
        const RobotNotice(
          'Kỹ năng tại máy',
          'Nói hoặc nhập lệnh, kiểm tra rồi xác nhận. Mic không tự bật. Chỉ gửi chữ qua mạng khi bạn chọn.',
        ),
        SkillStage(
          effect: controller.effect,
          sticker: controller.sticker,
          reduceMotion:
              preferences.reduceMotion ||
              MediaQuery.of(context).disableAnimations,
          plantLevel: controller.plantLevel,
        ),
        if (controller.stopwatch.isRunning ||
            controller.stopwatch.elapsedMilliseconds > 0 ||
            controller.effect == 'stopwatch')
          Text(
            '${(controller.stopwatch.elapsedMilliseconds / 1000).toStringAsFixed(1)} giây',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineMedium,
          ),
        if (controller.stepsActive || controller.effect == 'steps')
          Text('$steps bước trong phiên', textAlign: TextAlign.center),
        if (controller.effect == 'rps')
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            children: [
              for (var i = 0; i < 3; i++)
                OutlinedButton(
                  onPressed: () => controller.playRps(i),
                  child: Text(['Kéo', 'Búa', 'Bao'][i]),
                ),
            ],
          ),
        const SizedBox(height: 12),
        SelectableText(
          controller.message,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (info != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Text(info!),
          ),
        const SizedBox(height: 16),
        if (permissionSettings)
          OutlinedButton.icon(
            onPressed:
                busy
                    ? null
                    : () async {
                      await halt();
                      await openAppSettings();
                    },
            icon: const Icon(Icons.settings_outlined),
            label: const Text('Mở Cài đặt Android'),
          ),
        TextField(
          controller: input,
          enabled: !busy,
          maxLength: 1500,
          minLines: 1,
          maxLines: 4,
          decoration: const InputDecoration(
            labelText: 'Câu lệnh hoặc câu hỏi',
            hintText: 'Ví dụ: Hẹn giờ 10 giây',
          ),
          onSubmitted: (s) => controller.propose(s),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: busy || !controller.loaded ? null : listen,
              icon: Icon(listening ? Icons.mic : Icons.mic_none),
              label: const Text('Nói lệnh offline'),
            ),
            OutlinedButton(
              onPressed:
                  busy || !controller.loaded
                      ? null
                      : () => controller.propose(input.text),
              child: const Text('Phân tích lệnh'),
            ),
            OutlinedButton(onPressed: halt, child: const Text('Dừng kỹ năng')),
          ],
        ),
        if (controller.pending != null) ...[
          const SizedBox(height: 12),
          RobotNotice(
            'Xác nhận lệnh',
            controller.transcript,
            icon: Icons.check_circle_outline,
          ),
          FilledButton(
            onPressed: busy ? null : execute,
            child: const Text('Thực hiện'),
          ),
          TextButton(
            onPressed:
                busy
                    ? null
                    : () {
                      controller.pending = null;
                      controller.changed();
                    },
            child: const Text('Hủy, không thực hiện'),
          ),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton(
              onPressed: busy ? null : speak,
              child: const Text('Đọc phản hồi tại máy'),
            ),
            OutlinedButton(
              onPressed: busy ? null : askCloud,
              child: const Text('Hỏi trợ lý qua mạng'),
            ),
          ],
        ),
        const RobotSection('Khám phá'),
        RobotGroup(
          children: [
            RobotNav(
              title: 'Danh sách lệnh',
              subtitle: 'Ví dụ và giới hạn của từng kỹ năng',
              icon: Icons.apps,
              onTap:
                  busy
                      ? null
                      : () async {
                        await halt();
                        if (!context.mounted) return;
                        final phrase = await robotPush<String>(
                          context,
                          const RobotSkillCatalogScreen(),
                        );
                        if (mounted && phrase != null) {
                          input.text = phrase;
                          controller.propose(phrase);
                        }
                      },
            ),
            RobotNav(
              title: 'Ghi chú tại máy',
              subtitle: '${controller.notes.length} ghi chú • tìm và xóa',
              icon: Icons.note_alt_outlined,
              onTap:
                  busy
                      ? null
                      : () async {
                        await halt();
                        if (context.mounted) {
                          await robotPush(
                            context,
                            RobotSkillNotesScreen(controller: controller),
                          );
                        }
                      },
            ),
          ],
        ),
      ],
    );
  }
}

class RobotSkillCatalogScreen extends StatelessWidget {
  const RobotSkillCatalogScreen({super.key});
  @override
  Widget build(BuildContext context) => RobotPage(
    title: 'Danh sách lệnh',
    children: [
      const Text(
        'Chọn ví dụ chỉ điền câu, không tự chạy lệnh. Lời nói khác hoặc không chắc sẽ không thực thi.',
      ),
      for (final group
          in RobotSkillRegistry.examples.map((e) => e.group).toSet()) ...[
        RobotSection(group),
        RobotGroup(
          children: [
            for (final e in RobotSkillRegistry.examples.where(
              (e) => e.group == group,
            ))
              RobotNav(
                title: e.title,
                subtitle: '“${e.phrase}”\n${e.note}',
                icon: Icons.chevron_right,
                onTap: () => Navigator.pop(context, e.phrase),
              ),
          ],
        ),
      ],
    ],
  );
}

class RobotSkillNotesScreen extends StatefulWidget {
  const RobotSkillNotesScreen({super.key, required this.controller});
  final RobotSkillController controller;
  @override
  State<RobotSkillNotesScreen> createState() => _RobotSkillNotesScreenState();
}

class _RobotSkillNotesScreenState extends State<RobotSkillNotesScreen> {
  String filter = '', confirm = '';
  String? feedback;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final notes =
          widget.controller.notes.reversed
              .where(
                (n) => RobotSkillRegistry.normalize(
                  n['text']!,
                ).contains(RobotSkillRegistry.normalize(filter)),
              )
              .toList();
      return RobotPage(
        title: 'Ghi chú tại máy',
        children: [
          const Text(
            'Chỉ lưu trên điện thoại. Không tự gửi cho trợ lý hoặc đồng bộ.',
          ),
          TextField(
            decoration: const InputDecoration(labelText: 'Tìm ghi chú'),
            onChanged: (s) => setState(() => filter = s),
          ),
          if (feedback != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(feedback!),
            ),
          if (notes.isEmpty)
            const RobotEmpty(
              title: 'Chưa có ghi chú phù hợp',
              message: 'Tạo ghi chú từ màn kỹ năng.',
            ),
          for (final n in notes)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SelectableText(n['text']!),
                    Text(n['date']!.split('T').first),
                    if (confirm == n['id']) ...[
                      const Text('Xóa ghi chú này? Không thể hoàn tác.'),
                      Wrap(
                        spacing: 8,
                        children: [
                          FilledButton(
                            onPressed:
                                widget.controller.busy
                                    ? null
                                    : () async {
                                      await widget.controller.deleteNote(
                                        n['id']!,
                                      );
                                      if (mounted) {
                                        setState(() {
                                          confirm = '';
                                          feedback = widget.controller.message;
                                        });
                                      }
                                    },
                            child: const Text('Xác nhận xóa'),
                          ),
                          TextButton(
                            onPressed: () => setState(() => confirm = ''),
                            child: const Text('Giữ lại'),
                          ),
                        ],
                      ),
                    ] else
                      TextButton(
                        onPressed: () => setState(() => confirm = n['id']!),
                        child: const Text('Xóa'),
                      ),
                  ],
                ),
              ),
            ),
        ],
      );
    },
  );
}

class SkillStage extends StatefulWidget {
  const SkillStage({
    super.key,
    required this.effect,
    required this.sticker,
    required this.reduceMotion,
    required this.plantLevel,
  });
  final String effect, sticker;
  final bool reduceMotion;
  final int plantLevel;
  @override
  State<SkillStage> createState() => _SkillStageState();
}

class _SkillStageState extends State<SkillStage>
    with SingleTickerProviderStateMixin {
  late final animation = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 4),
  );
  bool get animated =>
      !widget.reduceMotion &&
      ['dance', 'breathe', 'sparkle', 'music', 'food'].contains(widget.effect);
  @override
  void initState() {
    super.initState();
    sync();
  }

  @override
  void didUpdateWidget(SkillStage old) {
    super.didUpdateWidget(old);
    sync();
  }

  void sync() {
    if (animated) {
      animation.repeat(reverse: true);
    } else {
      animation.stop();
      animation.value = 0;
    }
  }

  @override
  void dispose() {
    animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Biểu cảm robot: ${widget.effect.split(':').first}',
    image: true,
    child: SizedBox(
      height: 190,
      child: AnimatedBuilder(
        animation: animation,
        builder:
            (context, _) => CustomPaint(
              painter: _SkillPainter(
                widget.effect,
                widget.sticker,
                animation.value,
                widget.plantLevel,
              ),
              size: const Size(320, 190),
            ),
      ),
    ),
  );
}

class _SkillPainter extends CustomPainter {
  _SkillPainter(this.effect, this.sticker, this.t, this.plant);
  final String effect, sticker;
  final double t;
  final int plant;
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final color =
        effect.startsWith('light:')
            ? switch (effect.split(':').last) {
              'do' => Colors.redAccent,
              'vang' => Colors.amber,
              'tim' => Colors.purpleAccent,
              'hong' => Colors.pinkAccent,
              'xanh' => Colors.cyanAccent,
              _ => Colors.white70,
            }
            : const Color(0xff90f6e7);
    final paint = Paint()..color = color;
    if (effect.startsWith('light:')) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(24)),
        paint,
      );
      return;
    }
    canvas.save();
    canvas.translate(center.dx, center.dy);
    if (effect == 'dance') canvas.rotate((t - .5) * .16);
    if (effect == 'breathe') {
      canvas.drawCircle(
        Offset.zero,
        55 + t * 23,
        paint..color = color.withValues(alpha: .18),
      );
      paint.color = color;
    }
    if (effect == 'sparkle' || effect == 'holiday') {
      for (var i = 0; i < 8; i++) {
        final a = i * math.pi / 4;
        canvas.drawCircle(
          Offset(math.cos(a) * 105, math.sin(a) * 70),
          3 + 2 * t,
          paint,
        );
      }
    }
    if (effect == 'plant') {
      canvas.drawLine(
        const Offset(0, 45),
        const Offset(0, -35),
        paint..strokeWidth = 5,
      );
      for (var i = 0; i < math.min(plant, 6); i++) {
        final y = 25 - i * 10.0;
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(i.isEven ? -16 : 16, y),
            width: 35,
            height: 15,
          ),
          paint,
        );
      }
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(-28, 40, 56, 35),
          const Radius.circular(6),
        ),
        paint..color = Colors.orangeAccent,
      );
    } else {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(-93, -58, 186, 116),
          const Radius.circular(40),
        ),
        paint..color = const Color(0xff182842),
      );
      paint.color = color;
      final eyes = effect == 'surprise' ? 20.0 : 11.0;
      canvas.drawOval(
        Rect.fromCenter(
          center: const Offset(-36, -10),
          width: 26,
          height: eyes * 2,
        ),
        paint,
      );
      canvas.drawOval(
        Rect.fromCenter(
          center: const Offset(36, -10),
          width: 26,
          height: eyes * 2,
        ),
        paint,
      );
      if (sticker == 'glasses') {
        paint
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3;
        for (final x in [-36.0, 36.0]) {
          canvas.drawCircle(Offset(x, -10), 23, paint);
        }
        canvas.drawLine(const Offset(-13, -10), const Offset(13, -10), paint);
        paint.style = PaintingStyle.fill;
      }
      if (effect == 'food') {
        canvas.drawOval(
          Rect.fromCenter(
            center: const Offset(0, 30),
            width: 35,
            height: 5 + 20 * t,
          ),
          paint,
        );
      } else {
        paint
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4;
        canvas.drawArc(
          const Rect.fromLTWH(-22, 6, 44, 30),
          0,
          math.pi,
          false,
          paint,
        );
        paint.style = PaintingStyle.fill;
      }
      if (effect == 'cat') {
        final path =
            Path()
              ..moveTo(-70, -45)
              ..lineTo(-70, -80)
              ..lineTo(-35, -55)
              ..moveTo(70, -45)
              ..lineTo(70, -80)
              ..lineTo(35, -55);
        canvas.drawPath(path, paint);
      }
      if (effect.startsWith('dice:')) {
        final text = TextPainter(
          text: TextSpan(
            text: effect.split(':').last,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 36,
              fontWeight: FontWeight.bold,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        text.paint(canvas, Offset(-text.width / 2, 45));
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SkillPainter old) =>
      old.effect != effect ||
      old.sticker != sticker ||
      old.t != t ||
      old.plant != plant;
}
