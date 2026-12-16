import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// 逆地理编码（坐标 → 具体地点名称），免 key 方案：
/// 1) 高德网页端 regeo：返回省市区 desc + 附近地标描述 pos（如「在XX大楼附近, 靠近XX路口」）
/// 2) 回退 BigDataCloud 免费逆地理（中文省市区）
/// 结果按坐标（4 位小数 ≈ 11m）缓存到本地，避免每次刷新车况都请求。
class GeoPlace {
  /// 具体地点名（第一行主显示），如「龙美莲花路附近」/「钟薇薇总部大楼附近」
  final String name;

  /// 补充描述（第二行），如「靠近龙美莲花路--新社口路口」
  final String detail;

  /// 省市区，如「广东省 广州市 番禺区」
  final String area;

  const GeoPlace({this.name = '', this.detail = '', this.area = ''});

  bool get isEmpty => name.isEmpty && detail.isEmpty && area.isEmpty;

  /// 给列表/摘要用的一行文字
  String get shortLine {
    if (detail.isNotEmpty && name.isNotEmpty) return '$name · $detail';
    return name.isNotEmpty ? name : detail;
  }

  Map<String, dynamic> toJson() => {'name': name, 'detail': detail, 'area': area};

  factory GeoPlace.fromJson(Map j) => GeoPlace(
        name: '${j['name'] ?? ''}',
        detail: '${j['detail'] ?? ''}',
        area: '${j['area'] ?? ''}',
      );
}

class GeoService {
  static const _prefs = 'lk_geo_cache';
  static const _kUserAgent = 'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Mobile Safari/537.36';

  static String _key(double lat, double lng) =>
      '${lat.toStringAsFixed(4)},${lng.toStringAsFixed(4)}';

  /// 查询坐标对应的地点名称。永远不抛异常；失败返回缓存或空 GeoPlace。
  static Future<GeoPlace> describe(double lat, double lng, {bool force = false}) async {
    final key = _key(lat, lng);
    final sp = await SharedPreferences.getInstance();
    if (!force) {
      final cached = sp.getString('$_prefs.$key');
      if (cached != null && cached.isNotEmpty) {
        try {
          return GeoPlace.fromJson(jsonDecode(cached) as Map);
        } catch (_) {}
      }
    }

    // 1) 高德网页端 regeo（免 key；pos 字段含附近地标/路口描述）
    try {
      final uri = Uri.parse('https://www.amap.com/service/regeo?longitude=$lng&latitude=$lat');
      final r = await http.get(uri, headers: {'User-Agent': _kUserAgent, 'Accept': 'application/json'})
          .timeout(const Duration(seconds: 8));
      if (r.statusCode == 200) {
        final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
        final d = j['data'];
        if ('${j['status']}' == '1' && d is Map) {
          final place = _fromAmap(d);
          if (!place.isEmpty) {
            await sp.setString('$_prefs.$key', jsonEncode(place.toJson()));
            return place;
          }
        }
      }
    } catch (_) {}

    // 2) BigDataCloud 免费逆地理（中文）
    try {
      final uri = Uri.parse(
          'https://api.bigdatacloud.net/data/reverse-geocode-client?latitude=$lat&longitude=$lng&localityLanguage=zh');
      final r = await http.get(uri).timeout(const Duration(seconds: 8));
      if (r.statusCode == 200) {
        final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
        final parts = <String>[
          '${j['principalSubdivision'] ?? ''}',
          '${j['city'] ?? ''}',
          '${j['locality'] ?? ''}',
        ].where((e) => e.isNotEmpty && e != 'null').toSet().toList();
        if (parts.isNotEmpty) {
          final place = GeoPlace(name: parts.length >= 2 ? parts[1] : parts[0], area: parts.join(' '));
          await sp.setString('$_prefs.$key', jsonEncode(place.toJson()));
          return place;
        }
      }
    } catch (_) {}

    return const GeoPlace();
  }

  /// 解析高德 regeo 的 data 对象 → GeoPlace。
  /// pos 示例：「在ZHONGWEIWEI总部大楼(钟薇薇总部大楼)附近, 靠近龙美莲花路--新社口路口」
  /// desc 示例：「广东省,广州市,番禺区」
  static GeoPlace _fromAmap(Map d) {
    final desc = '${d['desc'] ?? ''}';
    final area = desc
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    String name = '';
    String detail = '';
    final pos = '${d['pos'] ?? ''}';
    if (pos.isNotEmpty) {
      // 按逗号拆成：「在XX附近」与「靠近XX路口」
      final segs = pos
          .split(RegExp('[,，]'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      for (final seg in segs) {
        final cleaned = _cleanPlaceText(seg);
        if (cleaned.isEmpty) continue;
        if (name.isEmpty) {
          name = cleaned;
        } else if (detail.isEmpty) {
          detail = cleaned;
        }
      }
    }
    // pos 缺失时退而取最近道路名
    if (name.isEmpty) {
      final road = _nearestRoad(d);
      if (road.isNotEmpty) name = road;
    }
    // 再兜底：省市区
    if (name.isEmpty && area.isNotEmpty) {
      name = area.length >= 2 ? '${area[area.length - 2]}${area.last}' : area.last;
    }
    return GeoPlace(name: name, detail: detail, area: area.join(' '));
  }

  /// 清理高德 pos 文案：「在XX(YY)附近」→「XX附近」；去掉「靠近」「在」等虚词
  static String _cleanPlaceText(String seg) {
    var s = seg.trim();
    // 去掉括号里的别称：「ZHONGWEIWEI总部大楼(钟薇薇总部大楼)」→「ZHONGWEIWEI总部大楼」
    s = s.replaceAll(RegExp(r'\([^)]*\)'), '');
    s = s.replaceAll(RegExp(r'（[^）]*）'), '');
    // 去掉开头的「在」「靠近」「位于」等
    s = s.replaceFirst(RegExp(r'^(位于|在|靠近|附近于)'), '');
    // 收尾清理
    s = s.trim();
    if (s.endsWith('路口')) s = s.replaceAll('--', '·');
    return s;
  }

  static String _nearestRoad(Map d) {
    try {
      final roads = d['road_list'];
      if (roads is List && roads.isNotEmpty) {
        final sorted = List<Map>.from(roads.whereType<Map>());
        sorted.sort((a, b) {
          final da = double.tryParse('${a['distance'] ?? ''}') ?? 1e9;
          final db = double.tryParse('${b['distance'] ?? ''}') ?? 1e9;
          return da.compareTo(db);
        });
        final name = '${sorted.first['name'] ?? ''}';
        if (name.isNotEmpty) return '$name 附近';
      }
    } catch (_) {}
    return '';
  }
}
