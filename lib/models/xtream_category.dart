class XtreamCategory {
  XtreamCategory({required this.id, required this.name});

  final String id;
  final String name;

  Map<String, dynamic> toJson() => {'id': id, 'name': name};

  factory XtreamCategory.fromJson(Map<String, dynamic> json) => XtreamCategory(
        id: json['id'] as String,
        name: json['name'] as String,
      );
}
