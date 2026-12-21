import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:securlink/api/api_client.dart';
import 'package:securlink/api/models.dart';
import 'package:securlink/config.dart';

/// The contract of the SecurGest check calls with the server (D-204): paths,
/// multipart field names and the way the validation errors come back.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // kBaseUrl may carry a path (the dev server behind the Funnel).
  final prefisso = Uri.parse(kBaseUrl).path.replaceAll(RegExp(r'/+$'), '');

  Future<SecurlinkApi> api(MockClient client) async {
    FlutterSecureStorage.setMockInitialValues({'access_token': 'tok'});
    final a = SecurlinkApi(client: client);
    await a.init();
    return a;
  }

  final modulo = ModuloCheck(
    pianificazioneId: 2,
    sede: 'Sede',
    modello: 'Check',
    versioneId: 7,
    sezioni: const [],
    fotoMb: 10,
    fotoPerDomanda: 5,
  );

  test(
    'the check is sent as multipart with the names the server expects',
    () async {
      late http.BaseRequest visto;
      late String corpo;
      final client = MockClient((req) async {
        visto = req;
        corpo = latin1.decode(req.bodyBytes);
        return http.Response(
          jsonEncode({'message': 'Check inviato, con 1 non conformità.'}),
          201,
          headers: {'content-type': 'application/json'},
        );
      });
      final foto = File('${Directory.systemTemp.path}/check-prova.jpg')
        ..writeAsBytesSync([1, 2, 3]);
      final esito = await (await api(client)).inviaCheck(
        modulo: modulo,
        chiaveInvio: 'chiave-1',
        risposte: {
          'd_abc': RispostaDaInviare(
            risposta: 'No',
            nota: ' Scarico ',
            foto: [foto],
          ),
          'd_vuota': RispostaDaInviare(),
        },
        lat: 40.85,
        lon: 14.27,
        accuratezza: 12,
      );

      expect(esito.messaggio, 'Check inviato, con 1 non conformità.');
      expect(esito.avvisi, isEmpty);
      expect(visto.method, 'POST');
      expect(visto.url.path, '$prefisso/api/v1/preposto/check/2');
      expect(visto.headers['Authorization'], 'Bearer tok');
      expect(corpo, contains('name="versione_id"'));
      expect(corpo, contains('name="risposte[d_abc][risposta]"'));
      expect(corpo, contains('name="risposte[d_abc][nota]"'));
      expect(corpo, contains('Scarico'));
      expect(corpo, contains('name="foto[d_abc][]"'));
      expect(corpo, contains('name="gps_lat"'));
      expect(corpo, isNot(contains('d_vuota'))); // an empty answer is not sent
      expect(corpo, contains('name="chiave_invio"'));
      expect(corpo, contains('chiave-1'));
      // no fingerprint and no company in this form: the fields stay out
      expect(corpo, isNot(contains('name="impronta"')));
      expect(corpo, isNot(contains('name="azienda_id"')));
    },
  );

  test('without a position the check goes without the GPS fields', () async {
    late String corpo;
    final client = MockClient((req) async {
      corpo = latin1.decode(req.bodyBytes);
      return http.Response(
        '{"message":"ok"}',
        201,
        headers: {'content-type': 'application/json'},
      );
    });
    await (await api(client)).inviaCheck(
      modulo: modulo,
      chiaveInvio: 'c',
      risposte: {'d_abc': RispostaDaInviare(risposta: 'Sì')},
    );
    expect(corpo, isNot(contains('gps_lat')));
    expect(corpo, contains('risposte[d_abc][risposta]'));
  });

  test(
    'fingerprint, verified company and signature go with the check (D-268, D-269, D-283)',
    () async {
      late String corpo;
      final client = MockClient((req) async {
        corpo = latin1.decode(req.bodyBytes);
        return http.Response(
          jsonEncode({
            'message': 'Check inviato: tutto conforme.',
            'avvisi': ['Una foto di «Scavo» non è stata certificata.'],
          }),
          201,
          headers: {'content-type': 'application/json'},
        );
      });
      final firma = File('${Directory.systemTemp.path}/firma-prova.png')
        ..writeAsBytesSync([1, 2, 3]);
      final conImpronta = ModuloCheck.fromJson({
        'pianificazione_id': 2,
        'versione_id': 7,
        'impronta': 'a' * 40,
        'struttura': {'sezioni': []},
        'imprese': [
          {'id': 31, 'nome': 'Edil Demo S.r.l.'},
        ],
      });
      final esito = await (await api(client)).inviaCheck(
        modulo: conImpronta,
        chiaveInvio: 'c',
        aziendaId: 31,
        risposte: {
          'd_firma': RispostaDaInviare(risposta: 'Mario Rossi', foto: [firma]),
          'd_presenti': RispostaDaInviare(
            risposta: 'Bianchi Luca (Edil Demo S.r.l.)\nVerdi Anna (Ospite)',
          ),
          'd_ore': RispostaDaInviare(risposta: '1,5'),
        },
      );
      expect(corpo, contains('name="impronta"'));
      expect(corpo, contains('a' * 40));
      expect(corpo, contains('name="azienda_id"'));
      expect(corpo, contains('name="risposte[d_firma][risposta]"'));
      expect(corpo, contains('name="foto[d_firma][]"'));
      expect(corpo, contains('Verdi Anna (Ospite)'));
      expect(corpo, contains('name="risposte[d_ore][risposta]"'));
      expect(esito.avvisi.single, contains('non è stata certificata'));
    },
  );

  test('every validation message reaches the screen', () async {
    final client = MockClient(
      (req) async => http.Response(
        jsonEncode({
          'message': 'x',
          'errors': {
            'note.d_abc': [
              'Domanda 1: risposta non conforme, scrivi una nota.',
            ],
            'foto.d_abc': [
              'Domanda 1: risposta non conforme, aggiungi una foto.',
            ],
            'risposte.d_xyz': ['Domanda 2: scegli una risposta.'],
          },
        }),
        422,
        headers: {'content-type': 'application/json'},
      ),
    );
    try {
      await (await api(client)).inviaCheck(
        modulo: modulo,
        chiaveInvio: 'c',
        risposte: {},
      );
      fail('it had to be refused');
    } on ApiException catch (e) {
      expect(e.message, 'Domanda 1: risposta non conforme, scrivi una nota.');
      expect(e.dettagli.length, 3);
      expect(e.dettagli.last, 'Domanda 2: scegli una risposta.');
    }
  });

  test(
    'the list of the checks and the history come from the right paths',
    () async {
      final percorsi = <String>[];
      final client = MockClient((req) async {
        percorsi.add(req.url.path);
        final corpo = req.url.path.endsWith('storico')
            ? {'data': []}
            : {
                'data': {
                  'check': [
                    {
                      'pianificazione_id': 1,
                      'sede': {'nome': 'A'},
                      'modello': {'nome': 'M', 'domande': 3},
                      'frequenza': 'giornaliera',
                      'in_pausa': false,
                      'stato': 'da_fare',
                    },
                  ],
                  'collegato': true,
                },
              };
        return http.Response(
          jsonEncode(corpo),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final a = await api(client);
      final check = await a.check();
      await a.storicoCheck();
      expect(check.single.daFare, isTrue);
      expect(percorsi, [
        '$prefisso/api/v1/preposto/check',
        '$prefisso/api/v1/preposto/check/storico',
      ]);
    },
  );

  test('the paths of the API are built on the base address', () async {
    final percorsi = <Uri>[];
    final client = MockClient((req) async {
      percorsi.add(req.url);
      return http.Response(
        '{"data":{"check":[]}}',
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    await (await api(client)).check();
    expect(percorsi.single.path, '$prefisso/api/v1/preposto/check');
    expect(percorsi.single.host, Uri.parse(kBaseUrl).host);
  });
}
