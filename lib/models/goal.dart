import '../core/dates.dart';

/// Something the family is saving for: retirement, a house, education.
class Goal {
  const Goal({
    this.id = '',
    required this.name,
    required this.targetAmount,
    required this.targetDate,
    this.linkedIds = const [],
    this.monthlySip = 0,
  });

  final String id;
  final String name;

  /// In today's rupees: the app adds inflation up to [targetDate].
  final double targetAmount;
  final DateTime targetDate;

  /// Holdings set aside for this goal.
  final List<String> linkedIds;

  /// What is already being invested each month towards it.
  final double monthlySip;

  Goal copyWith({String? id}) => Goal(
    id: id ?? this.id,
    name: name,
    targetAmount: targetAmount,
    targetDate: targetDate,
    linkedIds: linkedIds,
    monthlySip: monthlySip,
  );

  Map<String, Object?> toMap() => {
    'name': name,
    'targetAmount': targetAmount,
    'targetDate': toIsoDate(targetDate),
    'linkedIds': linkedIds,
    'monthlySip': monthlySip,
  };

  factory Goal.fromMap(String id, Map<String, Object?> m) => Goal(
    id: id,
    name: (m['name'] as String?) ?? '',
    targetAmount: (m['targetAmount'] as num?)?.toDouble() ?? 0,
    targetDate: fromIsoDate(m['targetDate']) ?? DateTime(2040),
    linkedIds: [
      for (final v in (m['linkedIds'] as List?) ?? const []) v as String,
    ],
    monthlySip: (m['monthlySip'] as num?)?.toDouble() ?? 0,
  );
}
