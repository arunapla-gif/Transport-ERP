class LorrySupplier {
  final int id;
  final String name;
  final String? city;
  final String? phone;
  final String? phone2;
  final String? notes;

  LorrySupplier({
    required this.id,
    required this.name,
    this.city,
    this.phone,
    this.phone2,
    this.notes,
  });

  factory LorrySupplier.fromJson(Map<String, dynamic> json) {
    return LorrySupplier(
      id: json['id'] is int ? json['id'] : int.parse(json['id'].toString()),
      name: (json['name'] ?? '').toString(),
      city: json['city']?.toString(),
      phone: json['phone']?.toString(),
      phone2: json['phone2']?.toString(),
      notes: json['notes']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'city': city,
        'phone': phone,
        'phone2': phone2,
        'notes': notes,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is LorrySupplier && other.id == id);

  @override
  int get hashCode => id.hashCode;
}

