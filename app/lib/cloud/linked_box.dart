/// Pudełko, z którego ten telefon dostaje powiadomienia.
class LinkedBox {
  final String id; // identyfikator pudełka na serwerze
  final String key; // klucz znany tylko pudełku i sparowanym telefonom
  final String deviceId; // adres Bluetooth
  final String name;

  const LinkedBox({required this.id, required this.key, required this.deviceId, required this.name});

  factory LinkedBox.fromJson(Map<String, dynamic> json) => LinkedBox(
        id: '${json['id'] ?? ''}',
        key: '${json['key'] ?? ''}',
        deviceId: '${json['device'] ?? ''}',
        name: '${json['name'] ?? ''}',
      );

  Map<String, dynamic> toJson() => {'id': id, 'key': key, 'device': deviceId, 'name': name};
}
