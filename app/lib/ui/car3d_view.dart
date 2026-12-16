import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/foundation.dart' show Factory;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/car_status.dart';
import 'theme.dart';

/// 3D 车模：2023 款领克 06 Remix Hero。
///
/// 与第三方蓝牙钥匙 App 同款的官方展厅方案：
/// - 页面：assets/hero3d/remix-showroom.html（PlayCanvas + 原厂车漆着色器 + HDR 反射）
/// - 车模：models/lynkco06-remix-hero-2023.glb（2023 款 Remix Hero 单体整车模型）
/// - 入场：Car.intro('drive') —— 车从远处开进画面、刹车点头、停稳
/// - 手势：WebView 挂 EagerGestureRecognizer，触摸即归 WebView，拖动旋转不跟外层滚动打架
class Car3dView extends StatefulWidget {
  final CarStatus? st;
  final double height;
  const Car3dView({super.key, this.st, this.height = 250});

  @override
  State<Car3dView> createState() => _Car3dViewState();
}

class _Car3dViewState extends State<Car3dView> with WidgetsBindingObserver {
  static const _ch = MethodChannel('lk06/native');
  WebViewController? _ctrl;
  bool _loading = true;
  String? _error;
  bool _ready = false;
  bool _pageLoaded = false;
  bool? _lastLocked;

  // 原厂 Remix 车漆（remix-loader.js 支持的 5 套色漆）
  static const _paints = <String, ({String key, Color swatch})>{
    '墨绿': (key: 'green', swatch: Color(0xFF195735)),
    '粉色': (key: 'pink', swatch: Color(0xFFFBD3F4)),
    '白色': (key: 'white', swatch: Color(0xFFFFFFFF)),
    '灰色': (key: 'gray', swatch: Color(0xFF524F4B)),
    '亮绿': (key: 'lime', swatch: Color(0xFF009F14)),
    '海湾蓝': (key: 'bayblue', swatch: Color(0xFF25B5C0)),
    '宝石蓝': (key: 'gemblue', swatch: Color(0xFF6E8FBF)),
  };
  String _paint = '墨绿';

  static const _kPaintPref = 'lk_car_paint';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _boot();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _boot() async {
    try {
      // 读取上次保存的车漆，重启后仍然生效
      try {
        final sp = await SharedPreferences.getInstance();
        final saved = sp.getString(_kPaintPref);
        if (saved != null && _paints.containsKey(saved)) {
          _paint = saved;
        }
      } catch (_) {}
      final base = await _ch.invokeMethod<String>('assetServerUrl');
      if (base == null || base.isEmpty) {
        if (mounted) setState(() { _loading = false; _error = '本地资源服务启动失败'; });
        return;
      }
      final paintKey = _paints[_paint]!.key;
      final controller = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setBackgroundColor(const Color(0x00000000))
        ..setNavigationDelegate(NavigationDelegate(
          onPageFinished: (_) {
            _pageLoaded = true;
          },
          onWebResourceError: (e) {
            if (e.isForMainFrame == true && mounted) {
              setState(() { _loading = false; _error = '车模加载失败：${e.description}'; });
            }
          },
        ))
        ..addJavaScriptChannel('CarNative', onMessageReceived: (msg) {
          final m = msg.message;
          if (m == 'ready') {
            if (!mounted) return;
            setState(() { _ready = true; _loading = false; });
            _pushState(instant: true);
            // 入场动画：车从远处开进画面、刹车停稳（与第三方一致）
            _js("window.Car && Car.intro && Car.intro('drive')");
          } else if (m.startsWith('failed|')) {
            if (mounted) setState(() { _loading = false; _error = '车模初始化失败：${m.substring(7)}'; });
          }
        });
      // 关掉 WebView 的滚动条/回弹，避免加载时出现横竖滚动条影响观感
      try {
        final platform = controller.platform;
        if (platform is AndroidWebViewController) {
          await platform.setVerticalScrollBarEnabled(false);
          await platform.setHorizontalScrollBarEnabled(false);
          await platform.setOverScrollMode(WebViewOverScrollMode.never);
        }
      } catch (_) {}
      _ctrl = controller;
      await controller.loadRequest(Uri.parse(
          '$base/remix-showroom.html?a=38&e=9&drive=0&nointro=1&paint=$paintKey'));
    } catch (e) {
      if (mounted) setState(() { _loading = false; _error = '车模加载异常：$e'; });
    }
  }

  void _js(String code) {
    final c = _ctrl;
    if (c == null || !_pageLoaded) return;
    c.runJavaScript('(function(){try{$code}catch(e){}})();').catchError((_) {});
  }

  @override
  void didUpdateWidget(covariant Car3dView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_ready) {
      final locked = widget.st?.allLocked;
      if (_lastLocked != null && locked != null && locked != _lastLocked) {
        _js(locked ? 'Car.lock && Car.lock()' : 'Car.unlock && Car.unlock()');
        _lastLocked = locked;
      }
      _pushState(instant: true);
    }
  }

  /// 把实时车况同步到 3D 车模：锁车、车窗、天窗、后备箱、发动机
  void _pushState({bool instant = false}) {
    final s = widget.st;
    if (s == null || !_ready) return;
    final locked = s.allLocked;
    final trunk = s.trunkOpen;
    final sunroof = s.sunroofPos > 5;
    final winOpen = s.windowPos.any((v) => v > 30);
    final engine = s.engineRunning;
    final win = sunroof ? 2 : (winOpen ? 1 : 0);
    _lastLocked = locked;
    _js('Car.set({locked:${locked ? 'true' : 'false'},win:$win,trunk:${trunk ? 'true' : 'false'},'
        'engine:${engine ? 'true' : 'false'},dark:true}${instant ? ',true' : ''})');
  }

  void _pushPaint(String name) {
    final key = _paints[name]?.key ?? 'green';
    _js("Car.setDisplayPaint && Car.setDisplayPaint('$key')");
  }

  Future<void> _showPaintPicker() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.bg,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('车身颜色', style: AppText.title),
            const SizedBox(height: 16),
            Wrap(spacing: 14, runSpacing: 14, children: [
              for (final e in _paints.entries)
                GestureDetector(
                  onTap: () => Navigator.pop(ctx, e.key),
                  child: Column(children: [
                    Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        color: e.value.swatch,
                        shape: BoxShape.circle,
                        border: Border.all(
                            color: e.key == _paint ? AppColors.accent : AppColors.separator,
                            width: e.key == _paint ? 3 : 1),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(e.key, style: const TextStyle(fontSize: 12, color: AppColors.secondary)),
                  ]),
                ),
            ]),
          ]),
        ),
      ),
    );
    if (picked != null && picked != _paint) {
      setState(() => _paint = picked);
      _pushPaint(picked);
      // 记住选择：下次进入 App 时沿用
      try {
        final sp = await SharedPreferences.getInstance();
        await sp.setString(_kPaintPref, picked);
      } catch (_) {}
    }
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: widget.height,
      width: double.infinity,
      child: Stack(children: [
        Positioned.fill(
          child: _error != null
              ? Center(child: Text(_error!, style: AppText.caption, textAlign: TextAlign.center))
              : (_ctrl == null
                  ? const SizedBox.shrink()
                  : WebViewWidget(
                      controller: _ctrl!,
                      // 触摸立即交给 WebView：拖动旋转跟手，不被外层 CustomScrollView 抢走
                      gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
                        Factory<OneSequenceGestureRecognizer>(() => EagerGestureRecognizer()),
                      },
                    )),
        ),
        if (_loading) const _CarLoading(),
        // 车漆按钮：毛玻璃小圆钮，轻量不抢视线
        Positioned(
          right: 16,
          bottom: 10,
          child: Glass(
            circle: true,
            blur: 18,
            opacity: .5,
            shadow: BoxShadow(color: Colors.black.withValues(alpha: .07), blurRadius: 12, offset: const Offset(0, 3)),
            child: InkWell(
              onTap: _showPaintPicker,
              borderRadius: BorderRadius.circular(999),
              child: const SizedBox(
                width: 34,
                height: 34,
                child: Icon(CupertinoIcons.paintbrush_fill, size: 16, color: AppColors.secondary),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}


/// 模型加载中的轻量提示：脉动的「模型加载中」文字（不用转圈，避免视觉噪音）。
class _CarLoading extends StatefulWidget {
  const _CarLoading();

  @override
  State<_CarLoading> createState() => _CarLoadingState();
}

class _CarLoadingState extends State<_CarLoading> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat(reverse: true);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Center(
        child: AnimatedBuilder(
          animation: _ctrl,
          builder: (context, _) {
            final t = Curves.easeInOut.transform(_ctrl.value);
            return Column(mainAxisSize: MainAxisSize.min, children: [
              Text(
                '模型加载中',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.5,
                  color: AppColors.secondary.withValues(alpha: 0.45 + 0.45 * t),
                ),
              ),
              const SizedBox(height: 8),
              // 细小的进度条式脉动（不转圈）
              SizedBox(
                width: 56,
                height: 2.5,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: Stack(children: [
                    Container(color: AppColors.fill),
                    FractionallySizedBox(
                      widthFactor: 0.25 + 0.5 * t,
                      child: Container(
                        decoration: BoxDecoration(
                          color: AppColors.accent.withValues(alpha: 0.35 + 0.45 * t),
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ),
                    ),
                  ]),
                ),
              ),
            ]);
          },
        ),
      ),
    );
  }
}
