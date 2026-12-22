import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:securlink/api/api_client.dart';
import 'package:securlink/api/models.dart';
import 'package:securlink/check_offline.dart';

/// SecurCheck without network (D-285, SC6): the queue, the drafts and the
/// package on the phone, and how the queue reacts to the server.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory base;
  setUp(() => base = Directory.systemTemp.createTempSync('offline-'));
  tearDown(() => base.deleteSync(recursive: true));

  Future<SecurlinkApi> api(MockClient client) async {
    FlutterSecureStorage.setMockInitialValues({'access_token': 'tok'});
    final a = SecurlinkApi(client: client);
    await a.init();
    return a;
  }

  Future<CheckOffline> archivio(MockClient client) async {
    final o = CheckOffline(
      await api(client),
      cartella: () async => base,
      senzaRete: () async => false,
    );
    await o.apri(5);
    return o;
  }

  http.Response json(Object corpo, int stato) => http.Response(
    jsonEncode(corpo),
    stato,
    headers: {'content-type': 'application/json'},
  );

  final modulo = ModuloCheck.fromJson({
    'pianificazione_id': 2,
    'sede': {'id': 1, 'nome': 'Porto'},
    'modello': {'id': 3, 'nome': 'Giro'},
    'versione_id': 7,
    'impronta': 'a' * 40,
    'struttura': {'sezioni': []},
  });

  File foto(String nome) =>
      File('${base.path}/$nome')..writeAsBytesSync([1, 2, 3]);

  test(
    'a queued check survives a restart and leaves when the network is back',
    () async {
      var rete = false;
      var stato = 201;
      final corpi = <String>[];
      final client = MockClient((req) async {
        if (!rete) throw const SocketException('offline');
        corpi.add(latin1.decode(req.bodyBytes));
        return json(
          stato == 201
              ? {'message': 'Check inviato.'}
              : {
                  'message': 'Troppo vecchio',
                  'errors': {
                    'compilato_il': [
                      'Il check è stato compilato più di 7 giorni fa',
                    ],
                  },
                },
          stato,
        );
      });
      final o = await archivio(client);
      final il = DateTime(2027, 3, 9, 18, 30);
      await o.accoda(
        modulo: modulo,
        risposte: {
          'd_a': RispostaDaInviare(
            risposta: 'No',
            nota: 'Rotto',
            foto: [foto('scatto.jpg')],
          ),
        },
        chiaveInvio: 'chiave-1',
        compilatoIl: il,
        lat: 40.85,
        lon: 14.26,
      );
      File('${base.path}/scatto.jpg').deleteSync(); // the camera's file goes

      // the app restarts: the check is still there, with its photo
      final dopo = await archivio(client);
      expect(dopo.daInviare, 1);
      final c = dopo.coda.single;
      expect(c.compilatoIl, il);
      expect(c.risposte['d_a']!.foto.single.existsSync(), isTrue);
      expect(dopo.inCoda(2), isTrue);

      // still no network: it stays, silently
      expect(await dopo.inviaCoda(), 0);
      expect(dopo.daInviare, 1);

      // refused: «Da sistemare» with the reason, never deleted by itself
      rete = true;
      stato = 422;
      expect(await dopo.inviaCoda(), 0);
      expect(dopo.coda.single.daSistemare, isTrue);
      expect(dopo.coda.single.motivo, contains('7 giorni'));
      expect(corpi.last, contains('name="compilato_il"'));
      expect(corpi.last, contains(il.toUtc().toIso8601String()));
      expect(corpi.last, contains('name="chiave_invio"'));
      expect(await dopo.inviaCoda(), 0); // a refused one is not retried alone

      // «Riprova» once the server accepts it: gone, with its folder
      stato = 201;
      expect(await dopo.riprova(dopo.coda.single), 1);
      expect(dopo.coda, isEmpty);
      expect(
        Directory('${base.path}/securcheck/u5/coda/chiave-1').existsSync(),
        isFalse,
      );
    },
  );

  test('a draft keeps answers and photos across a restart', () async {
    final client = MockClient((_) async => json({}, 200));
    final o = await archivio(client);
    final tenuta = await o.conservaFoto(2, foto('firma.png'));
    expect(tenuta.path, contains('/bozze/2/'));
    await o.salvaBozza(
      BozzaCheck(
        modulo: modulo,
        chiaveInvio: 'chiave-2',
        risposte: {
          'd_a': RispostaDaInviare(risposta: 'Sì'),
          'd_f': RispostaDaInviare(risposta: 'Mario Rossi', foto: [tenuta]),
        },
        aziendaId: 4,
        aggiornataIl: DateTime(2027, 3, 10, 9, 15),
      ),
    );

    final dopo = await archivio(client);
    final b = dopo.bozza(2)!;
    expect(b.chiaveInvio, 'chiave-2');
    expect(b.aziendaId, 4);
    expect(b.modulo.versioneId, 7);
    expect(b.modulo.impronta, 'a' * 40);
    expect(b.risposte['d_a']!.risposta, 'Sì');
    expect(b.risposte['d_f']!.foto.single.readAsBytesSync(), [1, 2, 3]);
    expect(dopo.haDati, isTrue);

    await dopo.eliminaBozza(2);
    expect(dopo.bozza(2), isNull);
    expect(
      Directory('${base.path}/securcheck/u5/bozze/2').existsSync(),
      isFalse,
    );
  });

  test('the package gives the forms and the checks of the day', () async {
    final oggi = DateTime.now();
    String data(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final client = MockClient(
      (_) async => json({
        'data': {
          'generato_il': oggi.toIso8601String(),
          'giorni_offline': 7,
          'limiti': {'foto_mb': 8, 'foto_per_domanda': 3},
          'versioni': [
            {
              'id': 7,
              'modello_id': 3,
              'impronta': 'b' * 40,
              'struttura': {
                'sezioni': [
                  {
                    'titolo': null,
                    'domande': [
                      {
                        'chiave': 'd_a',
                        'testo': 'Estintori?',
                        'tipo': 'scelta',
                        'opzioni': [
                          {'testo': 'Sì'},
                          {'testo': 'No', 'non_conforme': true},
                        ],
                      },
                    ],
                  },
                ],
              },
            },
          ],
          'check': [
            {
              'pianificazione_id': 2,
              'sede': {'id': 1, 'nome': 'Porto', 'citta': 'Napoli'},
              'modello': {'id': 3, 'nome': 'Giro', 'domande': 1},
              'versione_id': 7,
              'frequenza': 'giornaliera',
              'giorni': [
                {
                  'data': data(oggi),
                  'periodo': {'dal': data(oggi), 'al': data(oggi)},
                  'in_pausa': false,
                },
              ],
              'imprese': [
                {'id': 4, 'nome': 'Rossi S.r.l.'},
              ],
              'squadra': [],
            },
          ],
        },
      }, 200),
    );
    final o = await archivio(client);
    expect(o.haPacchetto, isFalse);
    expect(await o.aggiornaPacchetto(), isTrue);

    final m = o.moduloDalPacchetto(2)!;
    expect(
      [m.versioneId, m.impronta, m.sede, m.modello, m.fotoMb],
      [7, 'b' * 40, 'Porto', 'Giro', 8],
    );
    expect(m.sezioni.single.domande.single.chiave, 'd_a');
    expect(m.imprese.single.nome, 'Rossi S.r.l.');
    expect(o.moduloDalPacchetto(99), isNull);

    var giorno = o.checkDelGiorno(oggi).single;
    expect(
      [giorno.pianificazioneId, giorno.stato, giorno.daFare],
      [2, 'da_fare', true],
    );
    expect(o.checkDelGiorno(oggi.add(const Duration(days: 3))), isEmpty);

    // done with the network: without it, it keeps looking done
    await o.ricordaFatti([
      CheckDelGiorno.fromJson({
        'pianificazione_id': 2,
        'stato': 'fatto',
        'ultimo': {
          'id': 9,
          'il': '2027-03-10T08:00:00+01:00',
          'non_conformita': 2,
        },
        'periodo': {'dal': data(oggi), 'al': data(oggi)},
      }),
    ]);
    final dopo = await archivio(
      MockClient((_) async => throw const SocketException('x')),
    );
    expect(dopo.pacchettoIl, isNotNull);
    giorno = dopo.checkDelGiorno(oggi).single;
    expect(giorno.stato, 'fatto');
    expect(giorno.ultimoNonConformita, 2); // the result stays too
    expect(
      await dopo.aggiornaPacchetto(),
      isFalse,
    ); // offline: the old one stays
    expect(dopo.haPacchetto, isTrue);
  });

  test('logging out deletes the account folder', () async {
    final o = await archivio(MockClient((_) async => json({}, 200)));
    await o.accoda(
      modulo: modulo,
      risposte: {},
      chiaveInvio: 'chiave-3',
      compilatoIl: DateTime.now(),
    );
    expect(o.haDati, isTrue);
    await o.chiudi(cancella: true);
    expect(o.aperto, isFalse);
    expect(Directory('${base.path}/securcheck/u5').existsSync(), isFalse);
  });
}
