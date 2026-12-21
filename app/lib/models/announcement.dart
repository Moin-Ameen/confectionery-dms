import 'base_model.dart';

/// Message from the office to bookers / salesmen, shown in their app.
class Announcement implements BaseModel {
  @override
  final String id;
  String title;
  String body;
  List<String> to; // user ids; empty = all field staff
  String by;
  DateTime at;
  Map<String, String> readBy; // userId → ISO time read

  Announcement({
    required this.id,
    required this.title,
    required this.body,
    List<String>? to,
    this.by = '',
    DateTime? at,
    Map<String, String>? readBy,
  })  : to = to ?? [],
        at = at ?? DateTime.now(),
        readBy = readBy ?? {};

  bool isFor(String userId) => to.isEmpty || to.contains(userId);

  @override
  Map<String, dynamic> toMap() => {
        'id': id,
        'title': title,
        'body': body,
        'to': to,
        'by': by,
        'at': at.toIso8601String(),
        'readBy': readBy,
      };

  factory Announcement.fromMap(Map<String, dynamic> m) => Announcement(
        id: toS(m['id']),
        title: toS(m['title']),
        body: toS(m['body']),
        to: [for (final e in (m['to'] as List? ?? const [])) toS(e)],
        by: toS(m['by']),
        at: DateTime.tryParse(toS(m['at'])),
        readBy: {for (final e in ((m['readBy'] as Map?) ?? const {}).entries) e.key.toString(): toS(e.value)},
      );
}
