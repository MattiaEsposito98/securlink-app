import 'package:flutter_test/flutter_test.dart';
import 'package:securlink/api/models.dart';
import 'package:securlink/screens/risolvi_nc_screen.dart';

void main() {
  test('una non conformità assegnata si legge dal server (D-285, SC4)', () {
    final nc = NcAssegnata.fromJson({
      'id': 7,
      'numero': 'NC-0007',
      'domanda': 'Estintori a posto?',
      'risposta': 'No',
      'nota': null,
      'sede': {'id': 1, 'nome': 'Porto di Napoli'},
      'gravita': 'B',
      'termine': '2026-12-24',
      'stato': 'aperta',
      'stato_registro': 'scaduta',
      'foto': [3, 4],
    });
    expect(nc.numero, 'NC-0007');
    expect(nc.sede, 'Porto di Napoli');
    expect(nc.foto, [3, 4]);
    expect(nc.scaduta, isTrue);
    expect(terminaNc(nc), 'Scaduta il 24/12/2026');
  });

  test('senza termine e non scaduta', () {
    final senza = NcAssegnata.fromJson({
      'id': 1,
      'numero': 'NC-0001',
      'domanda': 'D',
      'stato': 'aperta',
      'stato_registro': 'aperta',
    });
    expect(terminaNc(senza), 'Senza termine');
    final entro = NcAssegnata.fromJson({
      'id': 2,
      'numero': 'NC-0002',
      'domanda': 'D',
      'termine': '2027-01-05',
      'stato_registro': 'aperta',
    });
    expect(terminaNc(entro), 'Entro il 05/01/2027');
    expect(entro.foto, isEmpty);
  });
}
