/// Broad groups used for asset allocation.
enum AssetClass {
  equity('Equity'),
  debt('Debt & fixed income'),
  gold('Gold'),
  realEstate('Real estate'),
  cash('Cash'),
  other('Other');

  const AssetClass(this.label);
  final String label;

  static AssetClass fromName(String? n) => AssetClass.values.firstWhere(
    (c) => c.name == n,
    orElse: () => AssetClass.other,
  );
}

/// Losses from earlier years still available to set off, for one member.
class CarriedLoss {
  const CarriedLoss({this.shortTerm = 0, this.longTerm = 0});

  final double shortTerm;
  final double longTerm;

  Map<String, Object?> toMap() => {'short': shortTerm, 'long': longTerm};

  factory CarriedLoss.fromMap(Map<String, Object?> m) => CarriedLoss(
    shortTerm: (m['short'] as num?)?.toDouble() ?? 0,
    longTerm: (m['long'] as num?)?.toDouble() ?? 0,
  );
}

/// Account-wide planning settings, synced like the rest of the data
/// (`users/{uid}/settings/app`).
class AppSettings {
  const AppSettings({
    this.targetAllocation = const {},
    this.inflationPct = 6,
    this.equityReturnPct = 11,
    this.debtReturnPct = 7,
    this.carriedLosses = const {},
    this.remindersOn = false,
  });

  /// Target % per asset class (empty = not set).
  final Map<AssetClass, double> targetAllocation;
  final double inflationPct;

  /// Return assumed for projections.
  final double equityReturnPct;
  final double debtReturnPct;

  /// Losses brought forward, by member id.
  final Map<String, CarriedLoss> carriedLosses;

  /// Phone reminders for maturities, SIPs, EMIs, premiums and tax dates.
  final bool remindersOn;

  AppSettings copyWith({
    Map<AssetClass, double>? targetAllocation,
    double? inflationPct,
    double? equityReturnPct,
    double? debtReturnPct,
    Map<String, CarriedLoss>? carriedLosses,
    bool? remindersOn,
  }) => AppSettings(
    targetAllocation: targetAllocation ?? this.targetAllocation,
    inflationPct: inflationPct ?? this.inflationPct,
    equityReturnPct: equityReturnPct ?? this.equityReturnPct,
    debtReturnPct: debtReturnPct ?? this.debtReturnPct,
    carriedLosses: carriedLosses ?? this.carriedLosses,
    remindersOn: remindersOn ?? this.remindersOn,
  );

  Map<String, Object?> toMap() => {
    'targetAllocation': {
      for (final e in targetAllocation.entries) e.key.name: e.value,
    },
    'inflationPct': inflationPct,
    'equityReturnPct': equityReturnPct,
    'debtReturnPct': debtReturnPct,
    'carriedLosses': {
      for (final e in carriedLosses.entries) e.key: e.value.toMap(),
    },
    'remindersOn': remindersOn,
  };

  factory AppSettings.fromMap(Map<String, Object?> m) => AppSettings(
    targetAllocation: {
      for (final e in ((m['targetAllocation'] as Map?) ?? const {}).entries)
        AssetClass.fromName(e.key as String): (e.value as num).toDouble(),
    },
    inflationPct: (m['inflationPct'] as num?)?.toDouble() ?? 6,
    equityReturnPct: (m['equityReturnPct'] as num?)?.toDouble() ?? 11,
    debtReturnPct: (m['debtReturnPct'] as num?)?.toDouble() ?? 7,
    carriedLosses: {
      for (final e in ((m['carriedLosses'] as Map?) ?? const {}).entries)
        e.key as String: CarriedLoss.fromMap(
          Map<String, Object?>.from(e.value as Map),
        ),
    },
    remindersOn: (m['remindersOn'] as bool?) ?? false,
  );
}
