import 'package:flutter/material.dart';

import '../l10n/l10n.dart';

const kProfileColors = [
  Colors.deepPurple,
  Colors.teal,
  Colors.orange,
  Colors.pink,
  Colors.blue,
  Colors.green,
];

class ViewerProfile {
  ViewerProfile({
    required this.id,
    required this.name,
    required this.colorIndex,
    required this.isRestricted,
    required this.createdAt,
    this.photoVersion = 0,
    this.isLocked = false,
  });

  static const String mainId = 'main';

  final String id;
  String name;
  int colorIndex;

  final bool isRestricted;
  final DateTime createdAt;
  final int photoVersion;

  final bool isLocked;

  bool get isMain => id == mainId;

  String get displayName => isMain && name == 'Main' ? tr('Main') : name;

  factory ViewerProfile.main() => ViewerProfile(
        id: mainId,
        name: 'Main',
        colorIndex: 0,
        isRestricted: false,
        createdAt: DateTime.now(),
      );

  ViewerProfile copyWith(
          {String? name, int? colorIndex, int? photoVersion, bool? isLocked}) =>
      ViewerProfile(
        id: id,
        name: name ?? this.name,
        colorIndex: colorIndex ?? this.colorIndex,
        isRestricted: isRestricted,
        createdAt: createdAt,
        photoVersion: photoVersion ?? this.photoVersion,
        isLocked: isLocked ?? this.isLocked,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'colorIndex': colorIndex,
        'isRestricted': isRestricted,
        'createdAt': createdAt.millisecondsSinceEpoch,
        'photoVersion': photoVersion,
        if (isLocked) 'isLocked': true,
      };

  factory ViewerProfile.fromJson(Map<String, dynamic> json) => ViewerProfile(
        id: json['id'] as String,
        photoVersion: (json['photoVersion'] as num?)?.toInt() ?? 0,
        name: json['name'] as String,
        colorIndex: json['colorIndex'] as int? ?? 0,
        isRestricted: json['isRestricted'] as bool? ?? false,
        isLocked: json['isLocked'] as bool? ?? false,
        createdAt:
            DateTime.fromMillisecondsSinceEpoch(json['createdAt'] as int? ?? 0),
      );
}
