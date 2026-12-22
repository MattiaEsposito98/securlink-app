import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'api/api_client.dart';
import 'api/models.dart';

/// A check filled and sent without network (D-285, SC6): it waits on the
/// phone, in its own folder with its photos, until the network is back.
/// Refused by the server (too old, site no longer his, template changed) it
/// stays as «Da sistemare» with the reason, and is never deleted by itself.
class CheckInCoda {
  CheckInCoda({
    required this.chiaveInvio,
    required this.modulo,
    required this.compilatoIl,
    required this.risposte,
    this.aziendaId,
    this.lat,
    this.lon,
    this.accuratezza,
    this.motivo,
  });

  final String chiaveInvio;
  final ModuloCheck modulo;

  /// When «Invia» was pressed: the server keeps this hour (D-285, SC5).
  final DateTime compilatoIl;
  final Map<String, RispostaDaInviare> risposte;
  final int? aziendaId;
  final double? lat;
  final double? lon;
  final double? accuratezza;

  /// Why the server refused it; null while it waits to be sent.
  String? motivo;

  bool get daSistemare => motivo != null;

  Map<String, dynamic> toJson() => {
    'chiave_invio': chiaveInvio,
    'modulo': modulo.json,
    'compilato_il': compilatoIl.toUtc().toIso8601String(),
    'risposte': risposteJson(risposte),
    'azienda_id': aziendaId,
    'lat': lat,
    'lon': lon,
    'accuratezza': accuratezza,
    'motivo': motivo,
  };

  static CheckInCoda fromJson(Map<String, dynamic> json, Directory cartella) =>
      CheckInCoda(
        chiaveInvio: json['chiave_invio'] as String,
        modulo: ModuloCheck.fromJson(json['modulo'] as Map<String, dynamic>),
        compilatoIl: DateTime.parse(json['compilato_il'] as String).toLocal(),
        risposte: risposteDa(
          json['risposte'] as Map<String, dynamic>?,
          cartella,
        ),
        aziendaId: json['azienda_id'] as int?,
        lat: (json['lat'] as num?)?.toDouble(),
        lon: (json['lon'] as num?)?.toDouble(),
        accuratezza: (json['accuratezza'] as num?)?.toDouble(),
        motivo: json['motivo'] as String?,
      );
}

/// A check left half-way (D-285, §4): saved at every answer, with photos and
/// signatures, and found again after closing the app, without network too.
/// One per planned check; it stays on the template version it had.
class BozzaCheck {
  BozzaCheck({
    required this.modulo,
    required this.chiaveInvio,
    required this.risposte,
    this.aziendaId,
    required this.aggiornataIl,
  });

  final ModuloCheck modulo;
  final String chiaveInvio;
  final Map<String, RispostaDaInviare> risposte;
  final int? aziendaId;
  final DateTime aggiornataIl;

  int get pianificazioneId => modulo.pianificazioneId;

  Map<String, dynamic> toJson() => {
    'modulo': modulo.json,
    'chiave_invio': chiaveInvio,
    'risposte': risposteJson(risposte),
    'azienda_id': aziendaId,
    'aggiornata_il': aggiornataIl.toUtc().toIso8601String(),
  };

  static BozzaCheck fromJson(Map<String, dynamic> json, Directory cartella) =>
      BozzaCheck(
        modulo: ModuloCheck.fromJson(json['modulo'] as Map<String, dynamic>),
        chiaveInvio: json['chiave_invio'] as String,
        risposte: risposteDa(
          json['risposte'] as Map<String, dynamic>?,
          cartella,
        ),
        aziendaId: json['azienda_id'] as int?,
        aggiornataIl: DateTime.parse(json['aggiornata_il'] as String).toLocal(),
      );
}

/// Answers on disk: the photos by file name, inside the folder of the draft
/// or of the queued check.
Map<String, dynamic> risposteJson(Map<String, RispostaDaInviare> risposte) => {
  for (final e in risposte.entries)
    e.key: {
      'risposta': e.value.risposta,
      'nota': e.value.nota,
      'foto': [for (final f in e.value.foto) f.uri.pathSegments.last],
    },
};

Map<String, RispostaDaInviare> risposteDa(
  Map<String, dynamic>? json,
  Directory cartella,
) => {
  for (final e in (json ?? const {}).entries)
    e.key: RispostaDaInviare(
      risposta: (e.value as Map)['risposta'] as String? ?? '',
      nota: e.value['nota'] as String? ?? '',
      foto: [
        for (final n in e.value['foto'] as List? ?? const [])
          if (File('${cartella.path}/$n').existsSync())
            File('${cartella.path}/$n'),
      ],
    ),
};

/// SecurCheck without network, only in the app (D-285, SC6; the site always
/// needs the network, D-286). Keeps in the app's private folder, one per
/// account:
/// - the **package** (`GET preposto/check/pacchetto`): the checks of the next
///   7 days with their questions, companies and team, refreshed at start, when
///   the app comes back to the front and when the network returns;
/// - the **queue** of the checks sent without network, sent again by itself
///   one at a time (oldest first) and deleted once the server has them;
/// - the **drafts** of the checks left half-way.
class CheckOffline extends ChangeNotifier {
  CheckOffline(
    this.api, {
    Future<Directory> Function()? cartella,
    Future<bool> Function()? senzaRete,
  }) : _cartellaBase = cartella ?? getApplicationSupportDirectory,
       _senzaRete = senzaRete ?? _nessunaRete;

  final SecurlinkApi api;
  final Future<Directory> Function() _cartellaBase;
  final Future<bool> Function() _senzaRete;

  Directory? _dir;
  Map<String, dynamic>? _pacchetto;
  DateTime? _pacchettoIl;
  // the checks known as done when the network was there: plan → end of the
  // period, non-conformities and hour, so without network a done check does
  // not look «to do» and keeps its result
  Map<String, Map<String, dynamic>> _fatti = {};
  final List<CheckInCoda> _coda = [];
  final Map<int, BozzaCheck> _bozze = {};
  bool _inviando = false;
  StreamSubscription<List<ConnectivityResult>>? _ascolto;
  Future<void> _scritture = Future.value();

  static Future<bool> _nessunaRete() async {
    final r = await Connectivity().checkConnectivity();
    return r.isEmpty || r.every((x) => x == ConnectivityResult.none);
  }

  /// True when the phone says there is no network at all (airplane mode):
  /// «Invia» puts the check in the queue straight away instead of waiting.
  Future<bool> senzaRete() async {
    try {
      return await _senzaRete();
    } on Object {
      return false;
    }
  }

  bool get aperto => _dir != null;
  DateTime? get pacchettoIl => _pacchettoIl;
  bool get haPacchetto => _pacchetto != null;
  List<CheckInCoda> get coda => List.unmodifiable(_coda);
  int get daInviare => _coda.where((c) => !c.daSistemare).length;
  BozzaCheck? bozza(int pianificazioneId) => _bozze[pianificazioneId];
  int get bozze => _bozze.length;
  bool inCoda(int pianificazioneId) =>
      _coda.any((c) => c.modulo.pianificazioneId == pianificazioneId);

  /// Something on this phone that logging out would lose.
  bool get haDati => _coda.isNotEmpty || _bozze.isNotEmpty;

  /// Loads what this account left on the phone.
  Future<void> apri(int utenteId) async {
    final dir = Directory(
      '${(await _cartellaBase()).path}/securcheck/u$utenteId',
    );
    if (_dir?.path == dir.path) return;
    _svuota();
    _dir = dir;
    await dir.create(recursive: true);
    await _leggi(dir);
    notifyListeners();
  }

  /// Sends the queue and refreshes the package when the network returns.
  void ascoltaRete() {
    _ascolto ??= Connectivity().onConnectivityChanged.listen((r) {
      if (r.any((x) => x != ConnectivityResult.none)) sincronizza();
    });
  }

  /// Logging out: with [cancella] the account's folder goes too (queue and
  /// drafts are lost: «Esci» says so first).
  Future<void> chiudi({bool cancella = false}) async {
    await _ascolto?.cancel();
    _ascolto = null;
    final dir = _dir;
    _svuota();
    await _scritture;
    if (cancella && dir != null && await dir.exists()) {
      await dir.delete(recursive: true);
    }
    notifyListeners();
  }

  void _svuota() {
    _dir = null;
    _pacchetto = null;
    _pacchettoIl = null;
    _fatti = {};
    _coda.clear();
    _bozze.clear();
  }

  Future<void> _leggi(Directory dir) async {
    final p = File('${dir.path}/pacchetto.json');
    if (await p.exists()) {
      try {
        final json = jsonDecode(await p.readAsString()) as Map<String, dynamic>;
        _pacchetto = json['data'] as Map<String, dynamic>?;
        _pacchettoIl = DateTime.tryParse(json['salvato_il'] as String? ?? '')
            ?.toLocal();
        _fatti = {
          for (final e in (json['fatti'] as Map? ?? const {}).entries)
            if (e.value is Map)
              '${e.key}': Map<String, dynamic>.from(e.value as Map),
        };
      } on Object {
        // a broken file: a new package will come with the network
      }
    }
    for (final (nome, file) in [
      ('coda', 'check.json'),
      ('bozze', 'bozza.json'),
    ]) {
      final cartella = Directory('${dir.path}/$nome');
      if (!await cartella.exists()) continue;
      await for (final sotto in cartella.list()) {
        if (sotto is! Directory) continue;
        final f = File('${sotto.path}/$file');
        if (!await f.exists()) continue;
        try {
          final json =
              jsonDecode(await f.readAsString()) as Map<String, dynamic>;
          if (nome == 'coda') {
            _coda.add(CheckInCoda.fromJson(json, sotto));
          } else {
            final b = BozzaCheck.fromJson(json, sotto);
            _bozze[b.pianificazioneId] = b;
          }
        } on Object {
          // unreadable: left where it is, not lost
        }
      }
    }
    _coda.sort((a, b) => a.compilatoIl.compareTo(b.compilatoIl));
  }

  /// Sends the queue, then refreshes the package. Network errors are silent.
  Future<void> sincronizza() async {
    if (_dir == null) return;
    await inviaCoda();
    await aggiornaPacchetto();
  }

  /// Downloads the package again; false without network (the old one stays).
  Future<bool> aggiornaPacchetto() async {
    final dir = _dir;
    if (dir == null) return false;
    try {
      final data = await api.pacchettoCheck();
      if (_dir?.path != dir.path) return false;
      _pacchetto = data;
      _pacchettoIl = DateTime.now();
      await _salvaPacchetto(dir);
      notifyListeners();
      return true;
    } on ApiException {
      return false;
    }
  }

  Future<void> _salvaPacchetto(Directory dir) => _scrivi(
    File('${dir.path}/pacchetto.json'),
    {
      'salvato_il': (_pacchettoIl ?? DateTime.now()).toUtc().toIso8601String(),
      'data': _pacchetto,
      'fatti': _fatti,
    },
  );

  /// The checks known as done, from the list read with the network: without
  /// network they keep looking done until their period ends.
  Future<void> ricordaFatti(List<CheckDelGiorno> elenco) async {
    final dir = _dir;
    if (dir == null) return;
    final fatti = {
      for (final c in elenco)
        if (c.stato == 'fatto' && c.periodoAl != null)
          '${c.pianificazioneId}': <String, dynamic>{
            'al': c.periodoAl,
            'non_conformita': c.ultimoNonConformita,
            'il': c.ultimoIl,
          },
    };
    if (jsonEncode(fatti) == jsonEncode(_fatti)) return;
    _fatti = fatti;
    if (_pacchetto != null) await _salvaPacchetto(dir);
  }

  String _data(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Map<String, dynamic>? _voce(int pianificazioneId) {
    for (final c in _pacchetto?['check'] as List? ?? const []) {
      if ((c as Map<String, dynamic>)['pianificazione_id'] ==
          pianificazioneId) {
        return c;
      }
    }
    return null;
  }

  Map<String, dynamic>? _giorno(Map<String, dynamic> voce, DateTime giorno) {
    final data = _data(giorno);
    for (final g in voce['giorni'] as List? ?? const []) {
      if ((g as Map<String, dynamic>)['data'] == data) return g;
    }
    return null;
  }

  /// The form of a check from the package, as `GET preposto/check/{id}` would
  /// give it; null if the package does not have it.
  ModuloCheck? moduloDalPacchetto(int pianificazioneId, {DateTime? giorno}) {
    final voce = _voce(pianificazioneId);
    if (voce == null) return null;
    Map<String, dynamic>? versione;
    for (final v in _pacchetto?['versioni'] as List? ?? const []) {
      if ((v as Map<String, dynamic>)['id'] == voce['versione_id']) {
        versione = v;
      }
    }
    if (versione == null) return null;
    return ModuloCheck.fromJson({
      'pianificazione_id': pianificazioneId,
      'sede': voce['sede'],
      'modello': voce['modello'],
      'periodo': _giorno(voce, giorno ?? DateTime.now())?['periodo'],
      'versione_id': versione['id'],
      'impronta': versione['impronta'],
      'struttura': versione['struttura'],
      'imprese': voce['imprese'],
      'squadra': voce['squadra'],
      'limiti': _pacchetto?['limiti'],
    });
  }

  /// Without network: the checks of the day from the package (empty if the
  /// package is older than 7 days).
  List<CheckDelGiorno> checkDelGiorno(DateTime oggi) {
    final elenco = <CheckDelGiorno>[];
    for (final v in _pacchetto?['check'] as List? ?? const []) {
      final voce = v as Map<String, dynamic>;
      final g = _giorno(voce, oggi);
      if (g == null) continue;
      final periodo = g['periodo'] as Map<String, dynamic>?;
      final noto = _fatti['${voce['pianificazione_id']}'];
      final fatto =
          periodo != null && noto != null && noto['al'] == periodo['al'];
      elenco.add(
        CheckDelGiorno.fromJson({
          ...voce,
          'periodo': periodo,
          'in_pausa': g['in_pausa'] ?? false,
          'ultimo': fatto
              ? {'non_conformita': noto['non_conformita'], 'il': noto['il']}
              : null,
          'stato': periodo == null
              ? 'non_previsto'
              : (fatto ? 'fatto' : 'da_fare'),
        }),
      );
    }
    elenco.sort((a, b) {
      final f = (a.daFare ? 0 : 1).compareTo(b.daFare ? 0 : 1);
      return f != 0 ? f : a.sede.toLowerCase().compareTo(b.sede.toLowerCase());
    });
    return elenco;
  }

  // ------------------------------------------------------------------ coda

  /// Puts a check in the queue: its photos are copied into its folder, so a
  /// draft or the camera's temporary files can go.
  Future<CheckInCoda> accoda({
    required ModuloCheck modulo,
    required Map<String, RispostaDaInviare> risposte,
    required String chiaveInvio,
    required DateTime compilatoIl,
    int? aziendaId,
    double? lat,
    double? lon,
    double? accuratezza,
  }) async {
    final dir = _dir;
    if (dir == null) throw StateError('Archivio dei check non aperto');
    final cartella = Directory('${dir.path}/coda/$chiaveInvio');
    await cartella.create(recursive: true);
    final copiate = <String, RispostaDaInviare>{};
    var n = 0;
    for (final e in risposte.entries) {
      final foto = <File>[];
      for (final f in e.value.foto) {
        foto.add(await f.copy('${cartella.path}/${n++}${_estensione(f)}'));
      }
      copiate[e.key] = RispostaDaInviare(
        risposta: e.value.risposta,
        nota: e.value.nota,
        foto: foto,
      );
    }
    final c = CheckInCoda(
      chiaveInvio: chiaveInvio,
      modulo: modulo,
      compilatoIl: compilatoIl,
      risposte: copiate,
      aziendaId: aziendaId,
      lat: lat,
      lon: lon,
      accuratezza: accuratezza,
    );
    await _scrivi(File('${cartella.path}/check.json'), c.toJson());
    _coda.removeWhere((x) => x.chiaveInvio == chiaveInvio);
    _coda.add(c);
    notifyListeners();
    return c;
  }

  /// Sends the waiting checks, one at a time. Stops at the first network
  /// error (they stay); a refusal marks the check «Da sistemare». Returns how
  /// many reached the server.
  Future<int> inviaCoda() async {
    if (_inviando || _dir == null) return 0;
    _inviando = true;
    var inviati = 0;
    try {
      for (final c in [..._coda]) {
        if (c.daSistemare || _dir == null) continue;
        try {
          await api.inviaCheck(
            modulo: c.modulo,
            risposte: c.risposte,
            chiaveInvio: c.chiaveInvio,
            aziendaId: c.aziendaId,
            compilatoIl: c.compilatoIl,
            lat: c.lat,
            lon: c.lon,
            accuratezza: c.accuratezza,
          );
          await _togli(c);
          inviati++;
        } on SessioneScadutaException {
          break;
        } on ApiException catch (e) {
          if (e.rete) break;
          c.motivo = e.dettagli.isNotEmpty ? e.dettagli.join('\n') : e.message;
          await _scrivi(_fileCoda(c), c.toJson());
        }
      }
    } finally {
      _inviando = false;
      notifyListeners();
    }
    return inviati;
  }

  /// «Riprova» on a refused check: it goes back to waiting and leaves now.
  Future<int> riprova(CheckInCoda c) async {
    c.motivo = null;
    await _scrivi(_fileCoda(c), c.toJson());
    notifyListeners();
    return inviaCoda();
  }

  /// «Elimina» on a refused check, chosen by the preposto.
  Future<void> elimina(CheckInCoda c) => _togli(c);

  File _fileCoda(CheckInCoda c) =>
      File('${_dir!.path}/coda/${c.chiaveInvio}/check.json');

  Future<void> _togli(CheckInCoda c) async {
    _coda.removeWhere((x) => x.chiaveInvio == c.chiaveInvio);
    final dir = _dir;
    if (dir != null) {
      final cartella = Directory('${dir.path}/coda/${c.chiaveInvio}');
      if (await cartella.exists()) await cartella.delete(recursive: true);
    }
    notifyListeners();
  }

  // ----------------------------------------------------------------- bozze

  Directory _cartellaBozza(int pianificazioneId) =>
      Directory('${_dir!.path}/bozze/$pianificazioneId');

  /// A photo or a signature of a draft is copied into the draft's folder at
  /// once: the camera's temporary file may vanish before the check is sent.
  Future<File> conservaFoto(int pianificazioneId, File f) async {
    if (_dir == null) return f;
    final cartella = _cartellaBozza(pianificazioneId);
    if (f.parent.path == cartella.path) return f;
    await cartella.create(recursive: true);
    final nome =
        '${DateTime.now().microsecondsSinceEpoch}_${Random().nextInt(1 << 32)}${_estensione(f)}';
    return f.copy('${cartella.path}/$nome');
  }

  Future<void> salvaBozza(BozzaCheck b) async {
    if (_dir == null) return;
    _bozze[b.pianificazioneId] = b;
    notifyListeners();
    final cartella = _cartellaBozza(b.pianificazioneId);
    await cartella.create(recursive: true);
    await _scrivi(File('${cartella.path}/bozza.json'), b.toJson());
    // the photos taken off the draft go
    final usate = {
      for (final r in b.risposte.values)
        for (final f in r.foto) f.uri.pathSegments.last,
    };
    await for (final f in cartella.list()) {
      final nome = f.uri.pathSegments.last;
      if (f is File &&
          nome != 'bozza.json' &&
          !nome.endsWith('.tmp') &&
          !usate.contains(nome)) {
        await f.delete();
      }
    }
  }

  Future<void> eliminaBozza(int pianificazioneId) async {
    final c = _bozze.remove(pianificazioneId);
    if (_dir == null) return;
    await _scritture;
    final cartella = _cartellaBozza(pianificazioneId);
    if (await cartella.exists()) await cartella.delete(recursive: true);
    if (c != null) notifyListeners();
  }

  // ------------------------------------------------------------------ disco

  /// Writes a JSON file whole (a temporary file renamed): a phone switched
  /// off half-way leaves the old file, never a broken one. One at a time.
  Future<void> _scrivi(File file, Map<String, dynamic> json) {
    final passo = _scritture.then((_) async {
      await file.parent.create(recursive: true);
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(jsonEncode(json), flush: true);
      await tmp.rename(file.path);
    });
    _scritture = passo.catchError((_) {});
    return passo;
  }

  static String _estensione(File f) {
    final nome = f.uri.pathSegments.last;
    final i = nome.lastIndexOf('.');
    return i > 0 ? nome.substring(i).toLowerCase() : '.jpg';
  }
}
