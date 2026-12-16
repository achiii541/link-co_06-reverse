/// 领克 06 实时车况（字段对齐 2026-11-11 抓包实测，全量透出）
class CarStatus {
  // ===== runningStatus =====
  final double fuelLevel;            // L（油箱 51L，能力集 V_FUEL_1=51）
  final bool oilPressureWarn;        // 机油压力警告
  final double coolantTemp;          // 水温 °C
  final double tripMeter1;           // 小计里程1 km
  final double tripMeter2;           // 小计里程2 km
  final double avgSpeed;             // 平均车速 km/h
  final double avgFuelConsumption;   // 均耗 L/100km

  // ===== climateStatus =====
  final double interiorTemp;         // -40 = 传感器未上电（车辆休眠）
  final int interiorPm25;
  final bool preClimateActive;       // 远程空调运行中
  final bool airCleanOn;             // 空气净化器
  final List<double> windowPos;      // 主驾/副驾/左后/右后 0-100
  final int sunroofPos;              // 天窗开度 0=关
  final List<int> seatHeatLv;        // 座椅加热 主驾/副驾/左后/右后 0-3

  // ===== drivingSafetyStatus =====
  final List<bool> doorLocked;       // true=已锁
  final List<bool> doorOpen;
  final bool trunkLocked;
  final bool trunkOpen;
  final bool hoodOpen;
  final bool epbOn;                  // 电子手刹

  // ===== basic / temStatus =====
  final int engineStatus;            // 原始值（1=熄火 2=运转）
  final double speed;                // 当前车速
  final int powerMode;               // 电源模式原始值
  final int distanceToEmpty;         // 续航 km
  final double latitude;
  final double longitude;
  final bool posTrusted;             // 定位可信

  // ===== pollutionStatus / additionalMaintenanceStatus =====
  final double odometer;             // 总里程 km
  final double voltage;              // 电瓶 V
  final int daysToService;
  final int distanceToService;       // 距保养 km
  final bool washerFluidLow;         // 玻璃水不足
  final List<double> tyrePressure;   // kPa
  final List<bool> tyreWarn;

  final DateTime? updatedAt;

  CarStatus({
    required this.fuelLevel,
    required this.oilPressureWarn,
    required this.coolantTemp,
    required this.tripMeter1,
    required this.tripMeter2,
    required this.avgSpeed,
    required this.avgFuelConsumption,
    required this.interiorTemp,
    required this.interiorPm25,
    required this.preClimateActive,
    required this.airCleanOn,
    required this.windowPos,
    required this.sunroofPos,
    required this.seatHeatLv,
    required this.doorLocked,
    required this.doorOpen,
    required this.trunkLocked,
    required this.trunkOpen,
    required this.hoodOpen,
    required this.epbOn,
    required this.engineStatus,
    required this.speed,
    required this.powerMode,
    required this.distanceToEmpty,
    required this.latitude,
    required this.longitude,
    required this.posTrusted,
    required this.odometer,
    required this.voltage,
    required this.daysToService,
    required this.distanceToService,
    required this.washerFluidLow,
    required this.tyrePressure,
    required this.tyreWarn,
    required this.updatedAt,
  });

  static const tankLiters = 51.0;

  factory CarStatus.fromJson(Map<String, dynamic> j) {
    double d(dynamic v) => double.tryParse('$v') ?? 0;
    int i(dynamic v) => v is num ? v.toInt() : (int.tryParse('${v ?? ''}') ?? 0);
    bool b(dynamic v) => '${v ?? 0}' == '1' || '${v ?? ''}' == 'true';

    final rs = _m(j, 'runningStatus');
    final cs = _m(j, 'climateStatus');
    final ds = _m(j, 'drivingSafetyStatus');
    final basic = _m(j, 'basic');
    final tem = _m(j, 'temStatus');
    final pol = _m(j, 'pollutionStatus');
    final am = _m(j, 'additionalMaintenanceStatus');
    final pos = _m(basic, 'position');

    final ts = DateTime.fromMillisecondsSinceEpoch(i(j['updateTime']));
    return CarStatus(
      fuelLevel: d(rs['fuelLevel']),
      oilPressureWarn: b(rs['engineOilPressureWarning']),
      coolantTemp: d(rs['engineCoolantTemperature']),
      tripMeter1: d(rs['tripMeter1']),
      tripMeter2: d(rs['tripMeter2']),
      avgSpeed: d(rs['avgSpeed']),
      avgFuelConsumption: d(rs['aveFuelConsumption']),
      interiorTemp: d(cs['interiorTemp']),
      interiorPm25: i(pol['interiorPM25']),
      preClimateActive: b(cs['preClimateActive']),
      airCleanOn: b(cs['airCleanSts']),
      windowPos: [
        d(cs['winPosDriver']),
        d(cs['winPosPassenger']),
        d(cs['winPosDriverRear']),
        d(cs['winPosPassengerRear']),
      ],
      sunroofPos: i(cs['sunroofPos']),
      seatHeatLv: [
        i(cs['drvHeatLv']),
        i(cs['passHeatLv']),
        i(cs['rlHeatLv']),
        i(cs['rrHeatLv']),
      ],
      doorLocked: [
        b(ds['doorLockStatusDriver']),
        b(ds['doorLockStatusPassenger']),
        b(ds['doorLockStatusDriverRear']),
        b(ds['doorLockStatusPassengerRear']),
      ],
      doorOpen: [
        b(ds['doorOpenStatusDriver']),
        b(ds['doorOpenStatusPassenger']),
        b(ds['doorOpenStatusDriverRear']),
        b(ds['doorOpenStatusPassengerRear']),
      ],
      trunkLocked: b(ds['trunkLockStatus']),
      trunkOpen: b(ds['trunkOpenStatus']),
      hoodOpen: b(ds['engineHoodOpenStatus']),
      epbOn: b(ds['electricParkBrakeStatus']),
      engineStatus: i(basic['engineStatus']),
      speed: d(basic['speed']),
      powerMode: i(tem['powerMode']),
      distanceToEmpty: i(basic['distanceToEmpty']),
      latitude: d(pos['latitude']),
      longitude: d(pos['longitude']),
      posTrusted: '${pos['posCanBeTrusted']}' == 'true',
      odometer: d(am['odometer']),
      voltage: d(am['voltage']),
      daysToService: i(am['daysToService']),
      distanceToService: i(am['distanceToService']),
      washerFluidLow: b(am['washerFluidLevelStatus']),
      tyrePressure: [
        d(am['tyreStatusDriver']),
        d(am['tyreStatusPassenger']),
        d(am['tyreStatusDriverRear']),
        d(am['tyreStatusPassengerRear']),
      ],
      tyreWarn: [
        b(am['tyrePreWarningDriver']),
        b(am['tyrePreWarningPassenger']),
        b(am['tyrePreWarningDriverRear']),
        b(am['tyrePreWarningPassengerRear']),
      ],
      updatedAt: i(j['updateTime']) > 0 ? ts : null,
    );
  }

  static Map<String, dynamic> _m(Map<String, dynamic> j, String k) =>
      (j[k] is Map<String, dynamic>) ? j[k] as Map<String, dynamic> : <String, dynamic>{};

  double get fuelPct => (fuelLevel / tankLiters * 100).clamp(0, 100);
  bool get allLocked => doorLocked.every((v) => v) && trunkLocked && !trunkOpen;
  bool get anyOpen => doorOpen.any((v) => v) || trunkOpen || hoodOpen;
  bool get engineRunning => engineStatus == 2 || speed > 0;
  bool get anySeatHeat => seatHeatLv.any((v) => v > 0);
  bool get anyWinOpen => windowPos.any((v) => v > 5) || sunroofPos > 5;
}

/// 车辆档案（favorite-vehicles）
class VehicleInfo {
  final String plateNo;
  final String modelName;
  final String seriesName;
  final String colorName;
  final String imageUrl;
  final String engineType; // ICE=燃油 EM=插混 EV=纯电

  const VehicleInfo({
    required this.plateNo,
    required this.modelName,
    required this.seriesName,
    required this.colorName,
    required this.imageUrl,
    required this.engineType,
  });

  factory VehicleInfo.fromJson(Map<String, dynamic> j) => VehicleInfo(
        plateNo: '${j['plateNo'] ?? ''}',
        modelName: '${j['itemName'] ?? j['modelName'] ?? ''}',
        seriesName: '${j['seriesName'] ?? ''}',
        colorName: '${j['colorName'] ?? ''}',
        imageUrl: '${j['skuImg'] ?? ''}',
        engineType: '${j['engineType'] ?? ''}',
      );
}

/// 车控指令族（同款调用换 serviceId；command 用于 RES 的 start/stop）
/// [kind] 区分指令类型：普通 serviceId 指令 / 极速升温 / 极速降温 / 自动泊车。
class CarCommand {
  final String serviceId;
  final String? command;
  final String label;
  final String confirmText;
  final bool dangerous; // 解锁/后备箱/熄火类需要强调
  final String kind; // 'cmd' | 'rapidHeat' | 'rapidCool' | 'rpa'
  const CarCommand(this.serviceId, this.label, this.confirmText,
      {this.command, this.dangerous = false, this.kind = 'cmd'});
}

const kCmdLock = CarCommand('RDL', '锁车', '确认锁定全部车门？');
const kCmdUnlock = CarCommand('RDU', '解锁', '解锁后车门可打开，确认解锁？', dangerous: true);
const kCmdFind = CarCommand('RHL', '寻车', '车辆将鸣笛并闪灯，确认寻车？');
const kCmdTrunk = CarCommand('RTL', '后备箱', '确认开启后备箱？', dangerous: true);
const kCmdStart = CarCommand('RES', '远程启动', '确认远程启动发动机并开启空调？');
const kCmdAc = CarCommand('RPC', '空调', '确认开启远程空调？');
const kCmdStop = CarCommand('RES', '熄火', '确认远程熄火并关闭空调？',
    command: 'stop', dangerous: true);

// 极速温控：官方说明为「开启空调并设置最高/最低温运行，15 分钟后自动关闭」
const kCmdRapidHeat = CarCommand('PAATHERM', '极速升温', '将开启空调最高温 + 座椅加热 3 档，约 15 分钟后自动关闭。确认开启极速升温？',
    kind: 'rapidHeat');
const kCmdRapidCool = CarCommand('PAATHERM', '极速降温', '将开启空调最低温 + 座椅通风 3 档，约 15 分钟后自动关闭。确认开启极速降温？',
    kind: 'rapidCool');

// 自动泊车：官方通过蓝牙数字钥匙链路（GLBLE SDK）执行，需手机蓝牙）连接车辆后操作。
const kCmdRpa = CarCommand('RPA', '自动泊车', '遥控泊车需要手机蓝牙连接车辆，并在车旁 10 米内操作。确认前往泊车？',
    kind: 'rpa');

const kCommands = <CarCommand>[
  kCmdLock,
  kCmdUnlock,
  kCmdFind,
  kCmdTrunk,
  kCmdStart,
  kCmdAc,
  kCmdStop,
  kCmdRapidHeat,
  kCmdRapidCool,
  kCmdRpa,
];

/// 车辆能力集（来自 /ms-vehicle-capability-set，可选）
class VehicleCaps {
  final Map<String, String> raw;
  const VehicleCaps(this.raw);

  bool get hasRpa => raw.containsKey('T_RPA_1_1') || raw.containsKey('T_RPA_1_2');
  bool get hasAc => raw['C_RES_1'] == 'Y' || raw.containsKey('V_TSP_1');
  /// 是否有远程空调能力（C_RWS 相关代表车窗/天窗，RCE 由能力集扩展隐式支持）
  bool get hasClimate => raw.containsKey('C_RES_1') || raw['V_ENGINE_1'] == '1';
}
