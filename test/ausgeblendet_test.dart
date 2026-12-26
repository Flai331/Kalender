import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/services/ics_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Ausgeblendete Termine wieder zurückholen.
///
/// Ausblenden löscht drüben nichts — es merkt sich nur eine Kennung.
/// Sie wieder zu vergessen reicht, damit der Termin beim nächsten Lesen
/// wieder dasteht.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> ausblenden(List<String> ids) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(IcsService.overriddenKey, ids);
  }

  test('einer kommt zurueck, die anderen bleiben weg', () async {
    await ausblenden(['a', 'b', 'c']);
    await IcsService.wiederZeigen('b');
    expect(await IcsService.overriddenIds(), {'a', 'c'});
  });

  test('einer, den es gar nicht gibt, aendert nichts', () async {
    await ausblenden(['a']);
    await IcsService.wiederZeigen('weg');
    expect(await IcsService.overriddenIds(), {'a'});
  });

  test('alle auf einmal', () async {
    await ausblenden(['a', 'b', 'c']);
    await IcsService.alleWiederZeigen();
    expect(await IcsService.overriddenIds(), isEmpty);
  });

  test('ohne Ausgeblendete wirft nichts', () async {
    await IcsService.alleWiederZeigen();
    await IcsService.wiederZeigen('a');
    expect(await IcsService.overriddenIds(), isEmpty);
  });
}
