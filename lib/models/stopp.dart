import 'package:kalender/services/geo_service.dart';

/// Auf welchem Weg ein Stopp liegt.
enum StoppWeg {
  hin('Hinweg'),
  zurueck('Rückweg'),
  beide('Hin und zurück');

  const StoppWeg(this.label);

  final String label;

  bool get aufHinweg => this != StoppWeg.zurueck;
  bool get aufRueckweg => this != StoppWeg.hin;

  static StoppWeg aus(String? name) => StoppWeg.values
      .firstWhere((w) => w.name == name, orElse: () => StoppWeg.hin);
}

/// Ein Halt unterwegs: jemanden abholen, tanken, schnell einkaufen.
///
/// Ein Stopp kostet zweierlei: den Umweg (den rechnet die Route) und die
/// Zeit, die man dort steht ([minuten]) - die kennt keine Karte, die muss
/// man sagen.
///
/// [punkt] steht drin, wenn der Stopp aus einem gespeicherten Ort kommt:
/// dann ist nichts nachzuschlagen. Sonst wird [adresse] gesucht, wie beim
/// Ziel eines Termins auch.
class Stopp {
  final String id;
  final String name;
  final String adresse;

  /// Aus welchem gespeicherten Ort er kommt - null bei freier Adresse.
  final String? ortId;

  final double? lat;
  final double? lon;

  /// Wie lange man dort steht.
  final int minuten;

  final StoppWeg weg;

  const Stopp({
    required this.id,
    required this.name,
    required this.adresse,
    this.ortId,
    this.lat,
    this.lon,
    this.minuten = 0,
    this.weg = StoppWeg.hin,
  });

  GeoPoint? get punkt =>
      lat == null || lon == null ? null : GeoPoint(lat!, lon!);

  /// Was im Blatt steht: der Name, sonst die Adresse.
  String get titel => name.trim().isEmpty ? adresse : name;

  Stopp copyWith({
    String? name,
    String? adresse,
    String? ortId,
    double? lat,
    double? lon,
    int? minuten,
    StoppWeg? weg,
  }) =>
      Stopp(
        id: id,
        name: name ?? this.name,
        adresse: adresse ?? this.adresse,
        ortId: ortId ?? this.ortId,
        lat: lat ?? this.lat,
        lon: lon ?? this.lon,
        minuten: minuten ?? this.minuten,
        weg: weg ?? this.weg,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'adresse': adresse,
        if (ortId != null) 'ortId': ortId,
        if (lat != null) 'lat': lat,
        if (lon != null) 'lon': lon,
        'minuten': minuten,
        'weg': weg.name,
      };

  factory Stopp.fromJson(Map<String, dynamic> json) => Stopp(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        adresse: json['adresse'] as String? ?? '',
        ortId: json['ortId'] as String?,
        lat: (json['lat'] as num?)?.toDouble(),
        lon: (json['lon'] as num?)?.toDouble(),
        minuten: (json['minuten'] as num?)?.toInt() ?? 0,
        weg: StoppWeg.aus(json['weg'] as String?),
      );

  /// Die Stopps eines Weges, in der Reihenfolge, in der man sie abfährt.
  ///
  /// Auf dem Rückweg andersherum: wer auf dem Hinweg erst tankt und dann
  /// jemanden abholt, setzt ihn zurück zuerst wieder ab.
  static List<Stopp> aufWeg(List<Stopp> alle, {required bool hin}) {
    final drauf =
        alle.where((s) => hin ? s.weg.aufHinweg : s.weg.aufRueckweg).toList();
    return hin ? drauf : drauf.reversed.toList();
  }

  /// Wie lange man auf diesem Weg insgesamt steht.
  static int aufenthalt(List<Stopp> alle, {required bool hin}) =>
      aufWeg(alle, hin: hin).fold(0, (summe, s) => summe + s.minuten);
}
