import 'ojt_requirement_doc.dart';

enum PhaseStatus { locked, inProgress, completed }

class OjtRequirementPhase {
  final String id;
  final int order;
  final String title;
  final String description;
  final PhaseStatus status;
  final List<OjtRequirementDoc> documents;

  /// 'documents', or 'final_details' for Stage 3 (Final Details): the student's final
  /// company and supervisor information form (no documents).
  final String kind;

  const OjtRequirementPhase({
    required this.id,
    required this.order,
    required this.title,
    required this.description,
    required this.status,
    required this.documents,
    this.kind = 'documents',
  });

  bool get isFinalDetails => kind == 'final_details';

  bool get isFulfilled => documents.every(
    (d) =>
        !d.uploadRequired ||
        d.optional ||
        d.status == RequirementDocStatus.submitted ||
        d.status == RequirementDocStatus.approved,
  );

  factory OjtRequirementPhase.fromJson(Map<String, dynamic> json) {
    return OjtRequirementPhase(
      id: json['id'].toString(),
      order: (json['order'] as num).toInt(),
      title: json['title'] as String,
      description: json['description'] as String,
      status: PhaseStatus.values.firstWhere(
        (s) => s.name == json['status'],
        orElse: () => PhaseStatus.locked,
      ),
      documents: (json['documents'] as List<dynamic>)
          .map((d) => OjtRequirementDoc.fromJson(d as Map<String, dynamic>))
          .toList(),
      kind: json['kind'] as String? ?? 'documents',
    );
  }

  OjtRequirementPhase copyWith({
    PhaseStatus? status,
    List<OjtRequirementDoc>? documents,
  }) {
    return OjtRequirementPhase(
      id: id,
      order: order,
      title: title,
      description: description,
      status: status ?? this.status,
      documents: documents ?? this.documents,
      kind: kind,
    );
  }
}
