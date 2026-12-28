/// Womit man zum Termin kommt.
///
/// Die Bahn fehlt mit Absicht: sie laesst sich nur mit einem eigenen
/// Google-Schluessel wirklich rechnen (Routes kann TRANSIT), und der freie
/// Dienst kennt nur Strassen. Eine erfundene Bahnzeit waere schlimmer als
/// keine - sie sieht aus wie eine Auskunft.
enum Fortbewegung {
  auto('Auto', 'DRIVE', 'driving'),
  fuss('Zu Fuß', 'WALK', 'foot'),
  rad('Fahrrad', 'BICYCLE', 'bike');

  const Fortbewegung(this.label, this.google, this.osrm);

  /// Wie es im Menue steht.
  final String label;

  /// Wie Google Routes es nennt.
  final String google;

  /// Das Profil des freien Routendienstes.
  final String osrm;

  /// Nur beim Auto kennt Google den Verkehr; fuer Fuss und Rad lehnt er
  /// `TRAFFIC_AWARE` sogar ab.
  bool get kenntVerkehr => this == Fortbewegung.auto;

  /// Wie Google Maps das Mittel im Link nennt.
  String get maps => switch (this) {
        Fortbewegung.auto => 'driving',
        Fortbewegung.fuss => 'walking',
        Fortbewegung.rad => 'bicycling',
      };

  /// Wie schnell man ohne Route unterwegs ist (km/h). Null heisst: nach
  /// der Entfernung gestaffelt, wie beim Auto.
  double? get tempo => switch (this) {
        Fortbewegung.auto => null,
        // Gemuetlich, nicht sportlich: wer zum Termin laeuft, rennt nicht.
        Fortbewegung.fuss => 4.8,
        Fortbewegung.rad => 15.0,
      };

  /// Wie viel laenger der Weg ist als die Luftlinie.
  ///
  /// Zu Fuss geht es quer durch, mit dem Auto um die Bloecke herum.
  double get umweg => switch (this) {
        Fortbewegung.auto => 1.3,
        Fortbewegung.fuss => 1.2,
        Fortbewegung.rad => 1.25,
      };

  /// Was vor und nach der eigentlichen Fahrt draufgeht: ausparken, am Ziel
  /// einen Platz suchen. Zu Fuss faellt das weg.
  int get grundminuten => switch (this) {
        Fortbewegung.auto => 3,
        Fortbewegung.fuss => 0,
        Fortbewegung.rad => 1,
      };

  static Fortbewegung aus(String? name) => Fortbewegung.values.firstWhere(
        (f) => f.name == name,
        orElse: () => Fortbewegung.auto,
      );
}
