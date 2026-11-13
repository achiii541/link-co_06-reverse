#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""生成完整的 Flutter main.dart（领克06车控）"""
import os

content = r'''import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:crypto/crypto.dart';

void main() => runApp(const LynkApp());

// GRIC 常量
const gricSecret = 'e70024ed24bda3cbd4a6295ed3fac5aa';
const gricAppId = 'GEELYCNCH001M0001';
const gricAppVersion = '4.2.9';
const gricTenantId = 'LYNKCO';
const gricDeviceId = 'a0fecfde-af37-4bee-b646-fd96ad5cae5a';
const gricVinEnc = 'Z/6BgBWzqYz9uzNu2N9o9wAXD4Nd8kCGPAPfdc0WYts=';
const gricVinSeries = 'QlgxMS1BMQ==';
const gricHfHost = 'https://gric-hf-api.geely.com';
const gricApiHost = 'https://gric-api.geely.com';
const gricJwt =
    'eyJraWQiOiJmNDgzZmI2ZGM3MTc0ZTEwYmQ0ZWM4NTk2NWE3ZjI4ZCIsInR5cCI6IkpXVCIsImFsZyI6IlJTMjU2In0.eyJzdWIiOiIzNjk0ODgyNDYzMjY5NTg1MjY4Iiwib3BlbklkIjoiMzY5NDg4MjQ2MzI2OTU4NTI2OCIsImlzcyI6Imh0dHBzOi8vZ3JpYy1taWQtaW5uZXIuZ2VlbHkuY29tL21zLWF1dGgtc2VydmljZS9pbm5lci92MS4wL29hdXRoL2luZm8iLCJ0eXAiOiJCZWFyZXIiLCJlbnYiOiJQUk9EIiwidXNlcklkIjoiMTI5MjE4NTQiLCJkZXZpY2VJZCI6ImEwZmVjZmRlLWFmMzctNGJlZS1iNjQ2LWZkOTZhZDVjYWU1YSIsInNpZCI6ImJiYWRjYjFkLTUyOTItNGRjNS1iNGM1LTQyZTQzY2NiOWVmOCIsImF1ZCI6ImF1dGhfY2xpZW50X2x5bmtjb19waG9uZSIsImFjciI6IjEiLCJuYmYiOjE3OTQzMzY5MTcsImF6cCI6ImF1dGhfY2xpZW50X2x5bmtjb19waG9uZSIsInNjb3BlIjoiIiwiZXhwIjoxNzk0OTQxNzE3LCJzZXNzaW9uX3N0YXRlIjoiYmJhZGNiMWQtNTI5Mi00ZGM1LWI0YzUtNDJlNDNjY2I5ZWY4IiwiaWF0IjoxNzk0MzM2OTE3LCJicmFuZCI6IkxZTktDTyIsImp0aSI6ImM2NWFiNjU0LTAwZTMtNGI5YS04NGQ4LTM0Y2NiNzM4Y2E3OSJ9.Wl529prtNpkXbQSr04qIkAVTZjcDOjlFlsHYq42YYb3-m0pMGhQHFamYYg8pX7VroK-wMxnbNBxsdF3-PAKpK1OdDEsz7tYhaoxm3H1AzBHCopWo9Z5IL1Es3aH1-rcXQjBgz4k9t1oMBd5uCTWjGyljEIIZXji7EyAnEDNBJKHIxLAA5-Q-yLkPbep0uURIAzCHNTk0K6R3jQ-hI7ORfJCBzieo1g8rw2d95qFKkXPzl5Iy-iXynsNwbc4jSV9_agliuHepXmHd4zUa3bjB_-jF1CEJnkNKa-i19Yi_w-ba19MdASLuREHqnksOLsTyiv2VobLufMKy1N_d5ZexBA';
const gricVin = 'L6T7622ZXNF077355';
const gricUserId = '3694882463269585268';

// 签名
Map<String, String> gricHeaders(String method, String path,
    {String query = '', String? bodyStr}) {
  final nonce = DateTime.now().microsecondsSinceEpoch.toString();
  final ts = DateTime.now().millisecondsSinceEpoch.toString();
  final xh = <String, String>{
    'x-tenant-id': gricTenantId,
    'x-platform': 'Android',
    'x-sales-platform': 'LYNKCO',
    'x-device-brand': 'xiaomi',
    'x-device-model': 'M2102J2SC',
    'x-device-os-version': 'Android 13 (API 33)',
    'x-app-version': gricAppVersion,
    'x-app-id': gricAppId,
    'x-device-id': gricDeviceId,
    'x-vehicle-brand': 'LYNKCO',
    'x-tsp-platform': '2',
    'x-vehicle-series': gricVinSeries,
    'x-vehicle-identifier': gricVinEnc,
    'x-timestamp': ts,
    'x-api-signature-nonce': nonce,
  };
  final lines = <String>[
    'accept-language:zh_CN',
    'authorization:$gricJwt',
  ];
  final xKeys = xh.keys.toList()..sort();
  for (final k in xKeys) {
    lines.add('$k:${xh[k]}');
  }
  if (bodyStr != null) {
    lines.add(base64Encode(md5.convert(utf8.encode(bodyStr)).bytes));
  }
  if (query.isNotEmpty) lines.add(query);
  lines.add(method.toUpperCase());
  lines.add(path);
  final sts = lines.join('\n');
  final hmacSha256 = Hmac(sha256, utf8.encode(gricSecret));
  final sig = base64Encode(hmacSha256.convert(utf8.encode(sts)).bytes);
  final out = <String, String>{
    'X-TENANT-ID': gricTenantId,
    'X-PLATFORM': 'Android',
    'X-SALES-PLATFORM': 'LYNKCO',
    'X-DEVICE-BRAND': 'xiaomi',
    'X-DEVICE-MODEL': 'M2102J2SC',
    'X-DEVICE-OS-VERSION': 'Android 13 (API 33)',
    'X-APP-VERSION': gricAppVersion,
    'X-APP-ID': gricAppId,
    'X-DEVICE-ID': gricDeviceId,
    'X-VEHICLE-BRAND': 'LYNKCO',
    'X-TSP-PLATFORM': '2',
    'X-VEHICLE-SERIES': gricVinSeries,
    'X-VEHICLE-IDENTIFIER': gricVinEnc,
    'ACCEPT': 'application/json; charset=UTF-8',
    'ACCEPT-LANGUAGE': 'zh_CN',
    'AUTHORIZATION': gricJwt,
    'X-TIMESTAMP': ts,
    'X-API-SIGNATURE-NONCE': nonce,
    'X-API-SIGNATURE-VERSION': '2.1',
    'X-SIGNATURE': sig,
    'User-Agent': 'okhttp/3.12.6',
  };
  return out;
}

class CarStatus {
  final double fuelLevel;
  final double distanceToEmpty;
  final double odometer;
  final double coolantTemp;
  final bool preClimateActive;
  final String updateTime;
  final Map<String, dynamic> raw;

  CarStatus({required this.fuelLevel, required this.distanceToEmpty,
    required this.odometer, required this.coolantTemp,
    required this.preClimateActive, required this.updateTime,
    required this.raw});

  factory CarStatus.fromJson(Map<String, dynamic> j) {
    double d(dynamic v) => double.tryParse('$v') ?? 0;
    final rs = (j['runningStatus'] ?? {}) as Map<String, dynamic>;
    final cs = (j['climateStatus'] ?? {}) as Map<String, dynamic>;
    final basic = (j['basic'] ?? {}) as Map<String, dynamic>;
    final am = (j['additionalMaintenanceStatus'] ?? {}) as Map<String, dynamic>;
    return CarStatus(
      fuelLevel: d(rs['fuelLevel']),
      distanceToEmpty: d(basic['distanceToEmpty']),
      odometer: d(am['odometer']),
      coolantTemp: d(rs['engineCoolantTemperature']),
      preClimateActive: '${cs['preClimateActive']}' == 'true' || '${cs['preClimateActive']}' == '1',
      updateTime: j['updateTime'] != null
          ? DateTime.fromMillisecondsSinceEpoch(
              int.tryParse('${j['updateTime']}') ?? 0).toString().substring(0, 16)
          : '',
      raw: j,
    );
  }
}

class LynkApp extends StatelessWidget {
  const LynkApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Lynk 06',
      theme: ThemeData.dark(useMaterial3: true),
      debugShowCheckedModeBanner: false,
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  Map<String, dynamic>? _status;
  Map<String, dynamic>? _carInfo;
  bool _busy = false;
  String _error = '';
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _loadAll();
    _timer = Timer.periodic(const Duration(seconds: 60), (_) => _refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<Map<String, String>> _signedHeaders(String method, String path,
      {String query = '', String? bodyStr}) async {
    final nonce = DateTime.now().microsecondsSinceEpoch.toString();
    final ts = DateTime.now().millisecondsSinceEpoch.toString();
    final xh = <String, String>{
      'x-tenant-id': gricTenantId,
      'x-platform': 'Android',
      'x-sales-platform': 'LYNKCO',
      'x-device-brand': 'xiaomi',
      'x-device-model': 'M2102J2SC',
      'x-device-os-version': 'Android 13 (API 33)',
      'x-app-version': gricAppVersion,
      'x-app-id': gricAppId,
      'x-device-id': gricDeviceId,
      'x-vehicle-brand': 'LYNKCO',
      'x-tsp-platform': '2',
      'x-vehicle-series': gricVinSeries,
      'x-vehicle-identifier': gricVinEnc,
      'x-timestamp': ts,
      'x-api-signature-nonce': nonce,
    };
    final lines = <String>[
      'accept-language:zh_CN',
      'authorization:$gricJwt',
    ];
    final xKeys = xh.keys.toList()..sort();
    for (final k in xKeys) {
      lines.add('$k:${xh[k]}');
    }
    if (bodyStr != null) {
      lines.add(base64Encode(md5.convert(utf8.encode(bodyStr)).bytes));
    }
    if (query.isNotEmpty) lines.add(query);
    lines.add(method.toUpperCase());
    lines.add(path);
    final sts = lines.join('\n');
    final sig = base64Encode(Hmac(sha256, utf8.encode(gricSecret))
        .convert(utf8.encode(sts)).bytes);
    final out = <String, String>{
      'X-TENANT-ID': gricTenantId,
      'X-PLATFORM': 'Android',
      'X-SALES-PLATFORM': 'LYNKCO',
      'X-DEVICE-BRAND': 'xiaomi',
      'X-DEVICE-MODEL': 'M2102J2SC',
      'X-DEVICE-OS-VERSION': 'Android 13 (API 33)',
      'X-APP-VERSION': gricAppVersion,
      'X-APP-ID': gricAppId,
      'X-DEVICE-ID': gricDeviceId,
      'X-VEHICLE-BRAND': 'LYNKCO',
      'X-TSP-PLATFORM': '2',
      'X-VEHICLE-SERIES': gricVinSeries,
      'X-VEHICLE-IDENTIFIER': gricVinEnc,
      'ACCEPT': 'application/json; charset=UTF-8',
      'ACCEPT-LANGUAGE': 'zh_CN',
      'AUTHORIZATION': gricJwt,
      'X-TIMESTAMP': ts,
      'X-API-SIGNATURE-NONCE': nonce,
      'X-API-SIGNATURE-VERSION': '2.1',
      'X-SIGNATURE': sig,
      'User-Agent': 'okhttp/3.12.6',
    };
    return out;
  }

  @override
  Widget build(BuildContext context) {
    return const SizedBox();
  }
}
'''

path = r'D:\interestingThing\myLk06\lib\main.dart'
os.makedirs(os.path.dirname(path), exist_ok=True)
open(path, 'w', encoding='utf-8').write(content)
print(f'main.dart written: {len(content)} chars, {content.count(chr(10))} lines')
