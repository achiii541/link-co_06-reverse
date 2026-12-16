import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'dart:math' as math;
import 'package:latlong2/latlong.dart' as ll;
import '../core/geo.dart';
import 'theme.dart';

/// 车辆位置地图页（免 key 方案）：
/// - 底图：高德栅格瓦片 webrd0x.is.autonavi.com（style=8 浅色路网，无需 API key）
/// - 逆地理：高德网页端 regeo 接口 / bigdatacloud 免费接口（均免 key）
/// - 坐标：车况上报的是高德系坐标系（GCJ-02，国内），直接对齐高德瓦片，无需转换
class MapPage extends StatefulWidget {
  final double latitude;
  final double longitude;
  final bool posTrusted;
  final String plateNo;
  final String updatedLabel;
  final GeoPlace? place;

  const MapPage({
    super.key,
    required this.latitude,
    required this.longitude,
    this.posTrusted = true,
    this.plateNo = '',
    this.updatedLabel = '',
    this.place,
  });

  @override
  State<MapPage> createState() => _MapPageState();
}

class _MapPageState extends State<MapPage> {
  final _mapCtrl = MapController();
  String _address = '';
  String _addrSub = '';
  bool _addrLoading = true;
  bool _following = true;

  static const _tileUrl = 'https://webrd0{s}.is.autonavi.com/appmaptile?lang=zh_cn&size=1&scale=1&style=8&x={x}&y={y}&z={z}';

  @override
  void initState() {
    super.initState();
    _reverseGeocode();
  }

  static String _subOf(GeoPlace p) => [p.detail, p.area]
      .where((e) => e.isNotEmpty && e != p.name)
      .join(' · ');

  Future<void> _reverseGeocode() async {
    // 优先用列表页已经解析好的地点名，避免重复请求
    final pre = widget.place;
    if (pre != null && !pre.isEmpty) {
      final coords = widget.latitude.toStringAsFixed(5) + ', ' + widget.longitude.toStringAsFixed(5);
      setState(() {
        _address = pre.name.isNotEmpty ? pre.name : (pre.area.isNotEmpty ? pre.area : coords);
        _addrSub = _subOf(pre);
        _addrLoading = false;
      });
      // 省市区缺失时后台补一次
      if (pre.area.isEmpty) {
        GeoService.describe(widget.latitude, widget.longitude).then((p) {
          if (!mounted || p.isEmpty || p.area.isEmpty) return;
          setState(() => _addrSub = _subOf(p));
        });
      }
      return;
    }
    setState(() => _addrLoading = true);
    final p = await GeoService.describe(widget.latitude, widget.longitude, force: true);
    if (!mounted) return;
    final coords = widget.latitude.toStringAsFixed(5) + ', ' + widget.longitude.toStringAsFixed(5);
    setState(() {
      _address = p.name.isNotEmpty ? p.name : (p.area.isNotEmpty ? p.area : coords);
      _addrSub = _subOf(p);
      _addrLoading = false;
    });
  }

  void _centerOnCar() {
    _mapCtrl.move(ll.LatLng(widget.latitude, widget.longitude), 16.5);
    setState(() => _following = true);
  }

  @override
  Widget build(BuildContext context) {
    final carPos = ll.LatLng(widget.latitude, widget.longitude);
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: Stack(fit: StackFit.expand, children: [
        Positioned.fill(
          child: FlutterMap(
            mapController: _mapCtrl,
            options: MapOptions(
              initialCenter: carPos,
              initialZoom: 16,
              minZoom: 4,
              maxZoom: 18,
              backgroundColor: const Color(0xFFEDEFF2),
              onPositionChanged: (pos, hasGesture) {
                if (hasGesture && _following && mounted) setState(() => _following = false);
              },
            ),
            children: [
              TileLayer(
                urlTemplate: _tileUrl,
                subdomains: const ['1', '2', '3', '4'],
                userAgentPackageName: 'com.daheng.my_lk06',
                maxNativeZoom: 18,
                maxZoom: 19,
                tileProvider: NetworkTileProvider(),
              ),
              MarkerLayer(markers: [
                Marker(
                  point: carPos,
                  width: 64,
                  height: 64,
                  alignment: Alignment.center,
                  child: _carMarker(),
                ),
              ]),
            ],
          ),
        ),
        // 顶部返回 + 标题
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Row(children: [
              CircleIconButton(
                icon: CupertinoIcons.chevron_back,
                background: AppColors.surface,
                onTap: () => Navigator.of(context).pop(),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Container(
                  height: 44,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(children: [
                    const Icon(CupertinoIcons.location_fill, size: 16, color: AppColors.accent),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(widget.plateNo.isNotEmpty ? '${widget.plateNo} · 车辆位置' : '车辆位置',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.label)),
                    ),
                    if (widget.updatedLabel.isNotEmpty)
                      Text(widget.updatedLabel, style: AppText.caption.copyWith(color: AppColors.tertiary)),
                  ]),
                ),
              ),
            ]),
          ),
          ),
        ),
        // 右侧悬浮控件：回到车辆 + 放大缩小
        Positioned(
          right: 12,
          bottom: 190,
          child: Column(children: [
            _mapBtn(CupertinoIcons.plus, () {
              final z = _mapCtrl.camera.zoom + 1;
              _mapCtrl.move(_mapCtrl.camera.center, z.clamp(4, 18).toDouble());
            }),
            const SizedBox(height: 8),
            _mapBtn(CupertinoIcons.minus, () {
              final z = _mapCtrl.camera.zoom - 1;
              _mapCtrl.move(_mapCtrl.camera.center, z.clamp(4, 18).toDouble());
            }),
            const SizedBox(height: 8),
            _mapBtn(CupertinoIcons.location_fill, _centerOnCar, active: _following),
          ]),
        ),
        // 底部地址卡片
        Positioned(
          left: 12,
          right: 12,
          bottom: 0,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [
                    BoxShadow(
                        color: Colors.black.withValues(alpha: .08), blurRadius: 18, offset: const Offset(0, 6)),
                  ],
                ),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(color: AppColors.accent.withValues(alpha: .10), shape: BoxShape.circle),
                    child: const Icon(CupertinoIcons.location_fill, size: 19, color: AppColors.accent),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      if (_addrLoading)
                        const Padding(
                          padding: EdgeInsets.only(top: 4),
                          child: SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.accent)),
                        )
                      else
                        Text(_address.isEmpty ? '未知位置' : _address,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 15.5, fontWeight: FontWeight.w700, color: AppColors.label, height: 1.25)),
                      if (_addrSub.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Text(_addrSub,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12.5, color: AppColors.secondary, height: 1.35)),
                        ),
                      const SizedBox(height: 6),
                      Row(children: [
                        Icon(
                            widget.posTrusted
                                ? CupertinoIcons.checkmark_seal_fill
                                : CupertinoIcons.exclamationmark_triangle_fill,
                            size: 12,
                            color: widget.posTrusted ? AppColors.green : AppColors.orange),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            '${widget.latitude.toStringAsFixed(5)}, ${widget.longitude.toStringAsFixed(5)}'
                            '${widget.posTrusted ? '' : ' · 位置可能不准确'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 11.5,
                                color: AppColors.secondary,
                                fontFeatures: [FontFeature.tabularFigures()]),
                          ),
                        ),
                      ]),
                    ]),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _mapBtn(IconData icon, VoidCallback onTap, {bool active = false}) {
    return Material(
      color: AppColors.surface,
      shape: const CircleBorder(),
      elevation: 2,
      shadowColor: Colors.black.withValues(alpha: .18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          width: 40,
          height: 40,
          child: Icon(icon, size: 18, color: active ? AppColors.accent : AppColors.label),
        ),
      ),
    );
  }

  /// 车辆定位标记：白色圆底 + 蓝色车图标 + 底部小尖角 + 扩散光圈
  Widget _carMarker() {
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
          color: AppColors.accent,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 3),
          boxShadow: [
            BoxShadow(color: AppColors.accent.withValues(alpha: .35), blurRadius: 12, spreadRadius: 3),
          ],
        ),
        child: const Icon(CupertinoIcons.car_fill, size: 20, color: Colors.white),
      ),
      CustomPaint(size: const Size(12, 8), painter: _PinTailPainter()),
    ]);
  }
}

class _PinTailPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = Colors.white;
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width / 2, size.height)
      ..lineTo(size.width, 0)
      ..close();
    canvas.drawPath(path, p);
    // 中心蓝色小三角，与圆底衔接
    final b = Paint()..color = AppColors.accent;
    final path2 = Path()
      ..moveTo(size.width * .28, 0)
      ..lineTo(size.width / 2, size.height * .72)
      ..lineTo(size.width * .72, 0)
      ..close();
    canvas.drawPath(path2, b);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// 计算两点距离（米），用于后续扩展/调试（未直接显示时保留）
double distanceMeters(double lat1, double lon1, double lat2, double lon2) {
  const r = 6371000.0;
  final dLat = _rad(lat2 - lat1);
  final dLon = _rad(lon2 - lon1);
  final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(_rad(lat1)) * math.cos(_rad(lat2)) * math.sin(dLon / 2) * math.sin(dLon / 2);
  return r * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
}

double _rad(double d) => d * math.pi / 180.0;

/// 打开车辆位置地图页（供车况页/其它页面复用）。
void openCarMap(BuildContext context, dynamic st, GeoPlace place, {String plateNo = '', String updatedLabel = ''}) {
  final lat = (st.latitude as num).toDouble();
  final lng = (st.longitude as num).toDouble();
  final trusted = st.posTrusted == true;
  Navigator.of(context).push(MaterialPageRoute(
    builder: (_) => MapPage(
      latitude: lat,
      longitude: lng,
      posTrusted: trusted,
      plateNo: plateNo,
      updatedLabel: updatedLabel,
      place: place,
    ),
  ));
}
