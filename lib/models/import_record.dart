/// Where an import came from.
enum ImportKind {
  mfCas('Mutual fund CAS'),
  dematCas('Demat CAS'),
  spreadsheet('Broker / Excel file');

  const ImportKind(this.label);
  final String label;

  static ImportKind fromName(String? name) => ImportKind.values.firstWhere(
    (k) => k.name == name,
    orElse: () => ImportKind.spreadsheet,
  );
}

/// What one import did, so it can be undone in one tap.
class ImportRecord {
  const ImportRecord({
    this.id = '',
    required this.kind,
    required this.fileName,
    required this.memberId,
    required this.at,
    this.createdIds = const [],
    this.previous = const {},
    this.txnIds = const [],
  });

  final String id;
  final ImportKind kind;
  final String fileName;
  final String memberId;
  final DateTime at;

  /// Investments (and trading accounts) this import created.
  final List<String> createdIds;

  /// Investments it changed, with how they were before (`toMap()`).
  final Map<String, Map<String, Object?>> previous;

  /// Transactions it added (ones already there are not listed).
  final List<String> txnIds;

  int get added => createdIds.length;
  int get updated => previous.length;

  ImportRecord copyWith({String? id}) => ImportRecord(
    id: id ?? this.id,
    kind: kind,
    fileName: fileName,
    memberId: memberId,
    at: at,
    createdIds: createdIds,
    previous: previous,
    txnIds: txnIds,
  );

  Map<String, Object?> toMap() => {
    'kind': kind.name,
    'fileName': fileName,
    'memberId': memberId,
    'at': at.toIso8601String(),
    'createdIds': createdIds,
    'previous': previous,
    'txnIds': txnIds,
  };

  factory ImportRecord.fromMap(String id, Map<String, Object?> m) =>
      ImportRecord(
        id: id,
        kind: ImportKind.fromName(m['kind'] as String?),
        fileName: (m['fileName'] as String?) ?? '',
        memberId: (m['memberId'] as String?) ?? '',
        at: DateTime.tryParse((m['at'] as String?) ?? '') ?? DateTime(2000),
        createdIds: [
          for (final v in (m['createdIds'] as List?) ?? const []) v as String,
        ],
        previous: {
          for (final e in ((m['previous'] as Map?) ?? const {}).entries)
            e.key as String: Map<String, Object?>.from(e.value as Map),
        },
        txnIds: [
          for (final v in (m['txnIds'] as List?) ?? const []) v as String,
        ],
      );
}
