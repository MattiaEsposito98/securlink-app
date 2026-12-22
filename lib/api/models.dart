import 'dart:io';

class Utente {
  Utente({
    required this.id,
    required this.nome,
    required this.email,
    this.username = '',
    required this.ambiente,
    required this.maxUploadMb,
    this.crediti,
    this.creditiRiservati = false,
    this.plugin = const ['preposto'],
  });

  factory Utente.fromJson(Map<String, dynamic> json) {
    final crediti = json['crediti'] as Map<String, dynamic>?;
    return Utente(
      id: json['id'] as int,
      nome: json['nome'] as String? ?? '',
      email: json['email'] as String? ?? '',
      username: json['username'] as String? ?? '',
      ambiente: json['ambiente'] as String? ?? 'sandbox',
      maxUploadMb: json['max_upload_mb'] as int? ?? 10,
      crediti: crediti?['disponibili'] as int?,
      creditiRiservati: crediti?['riservati'] as bool? ?? false,
      // Missing on servers (and saved profiles) older than D-204: back then
      // the account existed only with the Preposto plugin.
      plugin:
          (json['plugin'] as List<dynamic>?)?.whereType<String>().toList() ??
          const ['preposto'],
    );
  }

  final int id;
  final String nome;
  final String email;

  /// Con questo si entra (D-238); vuoto nei profili salvati prima.
  final String username;
  final String ambiente;
  final int maxUploadMb;

  /// Certificazioni ancora disponibili (null = informazione assente).
  final int? crediti;
  final bool creditiRiservati;

  /// Plugins of the account family that use the preposto account (D-204):
  /// `preposto` (certified photos) and/or `securgest` (periodic checks).
  /// The app shows only the functions of the active ones.
  final List<String> plugin;

  bool get haCertificazione => plugin.contains('preposto');
  bool get haSecurgest => plugin.contains('securgest');
  bool get haSecurmiss => plugin.contains('securmiss');

  bool get isTest => ambiente != 'production';
  int get maxUploadBytes => maxUploadMb * 1024 * 1024;

  Map<String, dynamic> toJson() => {
    'id': id,
    'nome': nome,
    'email': email,
    'username': username,
    'ambiente': ambiente,
    'max_upload_mb': maxUploadMb,
    if (crediti != null)
      'crediti': {'disponibili': crediti, 'riservati': creditiRiservati},
    'plugin': plugin,
  };
}

/// What the preposto declares when certifying: the photo/video documents
/// something that complies with the rules, or an irregularity.
enum Conformita {
  conforme('conforme', 'Conforme', 'Conformità', 'tutto a norma'),
  nonConforme(
    'non_conforme',
    'Non conforme',
    'Non conformità',
    'irregolarità riscontrata',
  );

  const Conformita(
    this.valoreApi,
    this.etichetta,
    this.titolo,
    this.sottotitolo,
  );

  final String valoreApi;
  final String etichetta;
  final String titolo;
  final String sottotitolo;

  String get suggerimentoDescrizione => this == conforme
      ? 'Spiega perché è conforme: cosa hai verificato e rispetto a quale requisito.'
      : 'Dettagli di questa segnalazione: dove si trova, cosa hai notato, eventuali azioni prese.';

  /// Null for evidences certified before this declaration existed.
  static Conformita? daApi(String? valore) {
    for (final c in values) {
      if (c.valoreApi == valore) return c;
    }
    return null;
  }
}

class Evidenza {
  Evidenza({
    required this.id,
    required this.codice,
    required this.nomeFile,
    required this.data,
    required this.ambiente,
    required this.descrizione,
    required this.mime,
    this.conformita,
    this.area = '',
    this.nonConformita = '',
  });

  factory Evidenza.fromJson(Map<String, dynamic> json) => Evidenza(
    id: json['id'] as int,
    codice: json['codice'] as String? ?? '',
    nomeFile: json['nome_file'] as String? ?? '',
    data: json['data'] as String? ?? '',
    ambiente: json['ambiente'] as String? ?? '',
    descrizione:
        json['descrizione'] as String? ?? json['nota'] as String? ?? '',
    mime: json['mime'] as String? ?? '',
    conformita: Conformita.daApi(json['esito'] as String?),
    area: json['area'] as String? ?? '',
    nonConformita: json['non_conformita'] as String? ?? '',
  );

  final int id;
  final String codice;
  final String nomeFile;
  final String data;
  final String ambiente;
  final String descrizione;
  final String mime;
  final Conformita? conformita;
  final String area;
  final String nonConformita;

  bool get isVideo => mime.startsWith('video/');
  bool get isTest => ambiente != 'production';
}

/// The two lists the preposto picks from, shared by everyone in the same
/// account family (group) and grown by users one entry at a time.
enum TipoVoce {
  area('area', 'Area', 'l\'area', 'una nuova area', 80, '(obbligatoria)', null),
  nonConformita(
    'non_conformita',
    'Non conformità',
    'la non conformità',
    'una nuova non conformità',
    60,
    '(oggetto, obbligatorio)',
    'Il titolo in poche parole, per esempio «Parapetto mancante». I dettagli li scrivi nella descrizione.',
  );

  const TipoVoce(
    this.valoreApi,
    this.titolo,
    this.scegli,
    this.nuova,
    this.limite,
    this.obbligo,
    this.aiuto,
  );

  final String valoreApi;
  final String titolo;
  final String scegli;
  final String nuova;

  /// Max characters of an entry: the non-conformity is a short subject, so
  /// the limit itself tells users that details belong in the description.
  final int limite;
  final String obbligo;
  final String? aiuto;
}

class ElenchiVoci {
  const ElenchiVoci({this.aree = const [], this.nonConformita = const []});

  factory ElenchiVoci.fromJson(Map<String, dynamic> json) => ElenchiVoci(
    aree: nomiVoci(json['area']),
    nonConformita: nomiVoci(json['non_conformita']),
  );

  final List<String> aree;
  final List<String> nonConformita;

  List<String> di(TipoVoce tipo) =>
      tipo == TipoVoce.area ? aree : nonConformita;

  ElenchiVoci con(TipoVoce tipo, List<String> voci) => tipo == TipoVoce.area
      ? ElenchiVoci(aree: voci, nonConformita: nonConformita)
      : ElenchiVoci(aree: aree, nonConformita: voci);
}

/// Everything the preposto declares before capturing: type, area and, for a
/// non-conformity, which one.
class Segnalazione {
  const Segnalazione({
    required this.conformita,
    required this.area,
    this.nonConformita,
  });

  final Conformita conformita;
  final String area;
  final String? nonConformita;
}

class PaginaEvidenze {
  PaginaEvidenze({
    required this.evidenze,
    required this.totale,
    required this.pagina,
    required this.pagine,
  });

  factory PaginaEvidenze.fromJson(Map<String, dynamic> json) => PaginaEvidenze(
    evidenze: (json['data'] as List)
        .map((e) => Evidenza.fromJson(e as Map<String, dynamic>))
        .toList(),
    totale: (json['meta'] as Map)['totale'] as int,
    pagina: (json['meta'] as Map)['pagina'] as int,
    pagine: (json['meta'] as Map)['pagine'] as int,
  );

  final List<Evidenza> evidenze;
  final int totale;
  final int pagina;
  final int pagine;
}

class EsitoCertificazione {
  EsitoCertificazione({required this.codice, required this.ambiente});

  factory EsitoCertificazione.fromJson(Map<String, dynamic> json) =>
      EsitoCertificazione(
        codice: json['codice'] as String? ?? '',
        ambiente: json['ambiente'] as String? ?? '',
      );

  final String codice;
  final String ambiente;
}

class EsitoVerifica {
  EsitoVerifica({
    required this.integra,
    required this.hashSalvato,
    required this.hashAttuale,
  });

  factory EsitoVerifica.fromJson(Map<String, dynamic> json) => EsitoVerifica(
    // The server also checks the marked manifest against the hash.
    integra:
        (json['integro'] as bool? ?? false) &&
        (json['manifest_coerente'] as bool? ?? false),
    hashSalvato: json['hash_certificato'] as String? ?? '',
    hashAttuale: json['hash_calcolato'] as String? ?? '',
  );

  final bool integra;
  final String hashSalvato;
  final String hashAttuale;
}

enum FormatoReport {
  pdf('PDF', 'Report leggibile'),
  zip('ZIP', 'Pacchetto completo con originale'),
  json('JSON', 'Dati strutturati'),
  xml('XML', 'Dati strutturati');

  const FormatoReport(this.etichetta, this.descrizione);
  final String etichetta;
  final String descrizione;
}

/// Names of a list of `{id, nome}` entries.
List<String> nomiVoci(Object? voci) => (voci as List? ?? const [])
    .map((v) => (v as Map)['nome'] as String)
    .toList();

// ---------------------------------------------------------------- SecurGest

/// One check to do (or done) in a site of the preposto: `GET /preposto/check`.
class CheckDelGiorno {
  CheckDelGiorno({
    required this.pianificazioneId,
    required this.sede,
    this.citta,
    required this.modello,
    required this.domande,
    required this.frequenza,
    this.periodoAl,
    required this.inPausa,
    required this.stato,
    this.ultimoNonConformita,
    this.ultimoIl,
  });

  factory CheckDelGiorno.fromJson(Map<String, dynamic> json) {
    final sede = json['sede'] as Map<String, dynamic>? ?? const {};
    final modello = json['modello'] as Map<String, dynamic>? ?? const {};
    final ultimo = json['ultimo'] as Map<String, dynamic>?;
    return CheckDelGiorno(
      pianificazioneId: json['pianificazione_id'] as int,
      sede: sede['nome'] as String? ?? '',
      citta: sede['citta'] as String?,
      modello: modello['nome'] as String? ?? '',
      domande: modello['domande'] as int? ?? 0,
      frequenza: json['frequenza'] as String? ?? 'giornaliera',
      periodoAl: (json['periodo'] as Map<String, dynamic>?)?['al'] as String?,
      inPausa: json['in_pausa'] as bool? ?? false,
      stato: json['stato'] as String? ?? 'non_previsto',
      ultimoNonConformita: ultimo?['non_conformita'] as int?,
      ultimoIl: ultimo?['il'] as String?,
    );
  }

  final int pianificazioneId;
  final String sede;
  final String? citta;
  final String modello;
  final int domande;
  final String frequenza;
  final String? periodoAl;
  final bool inPausa;

  /// `da_fare`, `fatto` or `non_previsto`.
  final String stato;
  final int? ultimoNonConformita;
  final String? ultimoIl;

  bool get daFare => stato == 'da_fare' && !inPausa;
}

/// A possible answer of a choice question; `nonConforme` marks the problem,
/// `gravita` (A…D, D-268) how serious it is, when the template says it.
class OpzioneCheck {
  OpzioneCheck({required this.testo, required this.nonConforme, this.gravita});

  factory OpzioneCheck.fromJson(Map<String, dynamic> json) => OpzioneCheck(
    testo: json['testo'] as String? ?? '',
    nonConforme: json['non_conforme'] as bool? ?? false,
    gravita: json['gravita'] as String?,
  );

  final String testo;
  final bool nonConforme;
  final String? gravita;
}

/// Conditional questions (D-285, SC2): shown only if the question `chiave`
/// (a choice, earlier in the template) got one of these answers.
class Condizione {
  Condizione({required this.chiave, required this.risposte});

  static Condizione? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final chiave = json['chiave'];
    if (chiave is! String) return null;
    return Condizione(
      chiave: chiave,
      risposte: [for (final r in json['risposte'] as List? ?? const []) '$r'],
    );
  }

  final String chiave;
  final List<String> risposte;
}

/// A question of a check template: `scelta`, `testo`, `foto`, `firma` (D-269),
/// `presenze` (D-271) or `ore` (D-272).
class DomandaCheck {
  DomandaCheck({
    required this.chiave,
    required this.testo,
    this.aiuto,
    required this.tipo,
    required this.obbligatoria,
    this.opzioni = const [],
    this.nota = 'no',
    this.foto = 'no',
    this.righe = 1,
    this.certifica = false,
    this.mostraSe,
  });

  factory DomandaCheck.fromJson(Map<String, dynamic> json) => DomandaCheck(
    chiave: json['chiave'] as String? ?? '',
    testo: json['testo'] as String? ?? '',
    aiuto: json['aiuto'] as String?,
    tipo: json['tipo'] as String? ?? 'scelta',
    obbligatoria: json['obbligatoria'] as bool? ?? true,
    opzioni: [
      for (final o in json['opzioni'] as List? ?? const [])
        OpzioneCheck.fromJson(o as Map<String, dynamic>),
    ],
    nota: json['nota'] as String? ?? 'no',
    foto: json['foto'] as String? ?? 'no',
    righe: json['righe'] as int? ?? 1,
    certifica: json['certifica'] as bool? ?? false,
    mostraSe: Condizione.fromJson(json['mostra_se']),
  );

  final String chiave;
  final String testo;
  final String? aiuto;
  final String tipo;
  final bool obbligatoria;
  final List<OpzioneCheck> opzioni;

  /// `no`, `facoltativa`, `se_nc` (required when non-conforming) or `sempre`.
  final String nota;
  final String foto;
  final int righe;

  /// The photos of this question are certified with SecurEvidence (D-281),
  /// when the family has it: the position of the phone is needed.
  final bool certifica;

  /// Shown only with certain answers to an earlier question (D-285, SC2).
  final Condizione? mostraSe;

  /// Is the note / photo needed given the chosen answer?
  /// Returns `no`, `facoltativa` or `obbligatoria`.
  static String serve(String regola, bool nonConforme) {
    if (regola == 'no') return 'no';
    if (regola == 'sempre' || (regola == 'se_nc' && nonConforme)) {
      return 'obbligatoria';
    }
    return regola == 'se_nc' ? 'no' : 'facoltativa';
  }
}

class SezioneCheck {
  SezioneCheck({this.titolo, required this.domande, this.mostraSe});

  factory SezioneCheck.fromJson(Map<String, dynamic> json) => SezioneCheck(
    titolo: json['titolo'] as String?,
    domande: [
      for (final d in json['domande'] as List? ?? const [])
        DomandaCheck.fromJson(d as Map<String, dynamic>),
    ],
    mostraSe: Condizione.fromJson(json['mostra_se']),
  );

  final String? titolo;
  final List<DomandaCheck> domande;

  /// The whole section is shown only with certain answers (D-285, SC2).
  final Condizione? mostraSe;
}

/// The form to fill: `GET /preposto/check/{id}`.
class ModuloCheck {
  ModuloCheck({
    required this.pianificazioneId,
    required this.sede,
    required this.modello,
    required this.versioneId,
    this.impronta,
    required this.sezioni,
    required this.fotoMb,
    required this.fotoPerDomanda,
    this.imprese = const [],
    this.squadra = const [],
    this.json = const {},
  });

  factory ModuloCheck.fromJson(Map<String, dynamic> json) {
    final limiti = json['limiti'] as Map<String, dynamic>? ?? const {};
    final struttura = json['struttura'] as Map<String, dynamic>? ?? const {};
    return ModuloCheck(
      pianificazioneId: json['pianificazione_id'] as int,
      sede: (json['sede'] as Map<String, dynamic>?)?['nome'] as String? ?? '',
      modello:
          (json['modello'] as Map<String, dynamic>?)?['nome'] as String? ?? '',
      versioneId: json['versione_id'] as int? ?? 0,
      impronta: json['impronta'] as String?,
      sezioni: [
        for (final s in struttura['sezioni'] as List? ?? const [])
          SezioneCheck.fromJson(s as Map<String, dynamic>),
      ],
      fotoMb: limiti['foto_mb'] as int? ?? 10,
      fotoPerDomanda: limiti['foto_per_domanda'] as int? ?? 5,
      imprese: [
        for (final i in json['imprese'] as List? ?? const [])
          ImpresaCheck.fromJson(i as Map<String, dynamic>),
      ],
      squadra: [
        for (final l in json['squadra'] as List? ?? const [])
          PresenteCheck.fromJson(l as Map<String, dynamic>),
      ],
      json: json,
    );
  }

  /// The JSON it was made from: a draft and a queued check keep it, so they
  /// stay on the template version they had (D-285, SC6).
  final Map<String, dynamic> json;

  final int pianificazioneId;
  final String sede;
  final String modello;
  final int versioneId;

  /// The fingerprint of the questions (D-283): sent back with the check, so
  /// the server notices a template changed while the preposto was filling it.
  final String? impronta;
  final List<SezioneCheck> sezioni;
  final int fotoMb;
  final int fotoPerDomanda;

  /// The companies that can be marked as «verified» (D-268): the owner of the
  /// site, the participants and those of today's team. Optional.
  final List<ImpresaCheck> imprese;

  /// Today's team of the site, for the attendance register (D-271).
  final List<PresenteCheck> squadra;

  int get totaleDomande => sezioni.fold(0, (n, s) => n + s.domande.length);

  /// The questions shown, given the chosen answers (key → answer text): the
  /// same rule as `StrutturaModello::visibili` on the server and the web page.
  /// A question is shown if its section is and its condition holds; a
  /// condition holds if the question it looks at is shown and has one of
  /// those answers, so a chain stops where a question disappears.
  Set<String> visibili(Map<String, String> risposte) {
    final viste = <String>{};
    bool vera(Condizione? c) =>
        c == null ||
        (viste.contains(c.chiave) &&
            c.risposte.contains((risposte[c.chiave] ?? '').trim()));
    for (final s in sezioni) {
      final sezione = vera(s.mostraSe);
      for (final d in s.domande) {
        if (sezione && vera(d.mostraSe)) viste.add(d.chiave);
      }
    }
    return viste;
  }
}

class ImpresaCheck {
  ImpresaCheck({required this.id, required this.nome});

  factory ImpresaCheck.fromJson(Map<String, dynamic> json) =>
      ImpresaCheck(id: json['id'] as int, nome: json['nome'] as String? ?? '');

  final int id;
  final String nome;
}

/// A worker of today's team. In the attendance answer the name carries the
/// company in brackets, so the training hours go to it (D-277).
class PresenteCheck {
  PresenteCheck({required this.id, required this.nome, this.impresa});

  factory PresenteCheck.fromJson(Map<String, dynamic> json) => PresenteCheck(
    id: json['id'] as int,
    nome: json['nome'] as String? ?? '',
    impresa: json['impresa'] as String?,
  );

  final int id;
  final String nome;
  final String? impresa;

  /// The line of the attendance answer, the same the web page writes.
  String get riga =>
      impresa == null || impresa!.isEmpty ? nome : '$nome ($impresa)';
}

/// What the server says after a check is sent: the message and the photos it
/// could not certify (D-281; the check is saved anyway).
class EsitoInvioCheck {
  EsitoInvioCheck({
    required this.messaggio,
    this.avvisi = const [],
    this.inCoda = false,
  });

  final String messaggio;
  final List<String> avvisi;

  /// No network: the check is saved on the phone and leaves by itself when
  /// the network is back (D-285, SC6).
  final bool inCoda;
}

/// A sent check in the history: `GET /preposto/check/storico`.
class CheckInviato {
  CheckInviato({
    required this.id,
    required this.compilatoIl,
    required this.sede,
    required this.modello,
    required this.domande,
    required this.nonConformita,
    this.impresa,
    this.punteggio,
    this.superato,
    this.ricevutoIl,
  });

  factory CheckInviato.fromJson(Map<String, dynamic> json) => CheckInviato(
    id: json['id'] as int,
    compilatoIl: json['compilato_il'] as String? ?? '',
    sede: (json['sede'] as Map<String, dynamic>?)?['nome'] as String? ?? '',
    modello:
        (json['modello'] as Map<String, dynamic>?)?['nome'] as String? ?? '',
    domande: json['domande'] as int? ?? 0,
    nonConformita: json['non_conformita'] as int? ?? 0,
    impresa: json['impresa'] as String?,
    punteggio: json['punteggio'] as int?,
    superato: json['superato'] as bool?,
    ricevutoIl: json['ricevuto_il'] as String?,
  );

  final int id;
  final String compilatoIl;

  /// When it reached the server (D-285, SC5); empty for older checks.
  final String? ricevutoIl;

  /// Filled without network and arrived at least 15 minutes later.
  bool get arrivatoDopo {
    final a = DateTime.tryParse(ricevutoIl ?? '');
    final c = DateTime.tryParse(compilatoIl);
    return a != null && c != null && a.difference(c).inMinutes.abs() >= 15;
  }

  final String sede;
  final String modello;
  final int domande;
  final int nonConformita;

  /// The verified company, if one was chosen (D-268).
  final String? impresa;

  /// The score (0-100) and the verdict against the template's threshold or
  /// critical questions (D-285, SC3); null when the template has none.
  final int? punteggio;
  final bool? superato;

  /// «Punteggio 85%, superato.» or '' (the same words as the server).
  String get frasePunteggio {
    final pezzi = [
      if (punteggio != null) 'Punteggio $punteggio%',
      if (superato != null) superato! ? 'superato' : 'non superato',
    ].join(', ');
    return pezzi.isEmpty
        ? ''
        : '${pezzi[0].toUpperCase()}${pezzi.substring(1)}.';
  }
}

class RispostaInviata {
  RispostaInviata({
    this.ordine,
    this.sezione,
    required this.domanda,
    required this.tipo,
    this.risposta,
    required this.nonConforme,
    this.nota,
    this.foto = const [],
  });

  factory RispostaInviata.fromJson(Map<String, dynamic> json) =>
      RispostaInviata(
        ordine: json['ordine'] as int?,
        sezione: json['sezione'] as String?,
        domanda: json['domanda'] as String? ?? '',
        tipo: json['tipo'] as String? ?? 'scelta',
        risposta: json['risposta'] as String?,
        nonConforme: json['non_conforme'] as bool? ?? false,
        nota: json['nota'] as String?,
        foto: [
          for (final f in json['foto'] as List? ?? const [])
            (f as Map<String, dynamic>)['id'] as int,
        ],
      );

  /// The number of the question in the template (D-285, SC2: it can skip,
  /// like 1, 3, 4, when some questions did not show up).
  final int? ordine;
  final String? sezione;
  final String domanda;
  final String tipo;
  final String? risposta;
  final bool nonConforme;
  final String? nota;
  final List<int> foto;
}

/// A sent check with its answers: `GET /preposto/check/compilati/{id}`.
class DettaglioCheck {
  DettaglioCheck({required this.riepilogo, required this.risposte});

  factory DettaglioCheck.fromJson(Map<String, dynamic> json) => DettaglioCheck(
    riepilogo: CheckInviato.fromJson(json),
    risposte: [
      for (final r in json['risposte'] as List? ?? const [])
        RispostaInviata.fromJson(r as Map<String, dynamic>),
    ],
  );

  final CheckInviato riepilogo;
  final List<RispostaInviata> risposte;
}

/// What the preposto typed for a question before sending.
class RispostaDaInviare {
  RispostaDaInviare({this.risposta = '', this.nota = '', List<File>? foto})
    : foto = foto ?? [];

  String risposta;
  String nota;
  final List<File> foto;
}

// ------------------------------------------------------------- SecurMiss

/// A cause the reporter can pick (D-207): the server hides the ones the family
/// does not use. The immediate actions are only a starting point.
class CasisticaNearMiss {
  CasisticaNearMiss({
    required this.id,
    required this.numero,
    required this.causa,
    required this.azioniImmediate,
  });

  factory CasisticaNearMiss.fromJson(Map<String, dynamic> json) =>
      CasisticaNearMiss(
        id: json['id'] as int,
        numero: json['numero'] as int? ?? 0,
        causa: json['causa'] as String? ?? '',
        azioniImmediate: json['azioni_immediate'] as String? ?? '',
      );

  final int id;
  final int numero;
  final String causa;
  final String azioniImmediate;
}

class SedeNearMiss {
  SedeNearMiss({required this.id, required this.nome, this.citta});

  factory SedeNearMiss.fromJson(Map<String, dynamic> json) => SedeNearMiss(
    id: json['id'] as int,
    nome: json['nome'] as String? ?? '',
    citta: json['citta'] as String?,
  );

  final int id;
  final String nome;
  final String? citta;

  String get etichetta =>
      citta == null || citta!.isEmpty ? nome : '$nome, $citta';
}

class VoceNearMiss {
  VoceNearMiss({required this.codice, required this.nome});

  factory VoceNearMiss.fromJson(Map<String, dynamic> json) => VoceNearMiss(
    codice: json['codice'] as String,
    nome: json['nome'] as String? ?? '',
  );

  final String codice;
  final String nome;
}

class NearMissInviato {
  NearMissInviato({
    required this.id,
    required this.numero,
    required this.sede,
    required this.dataEvento,
    required this.causa,
    required this.stato,
  });

  factory NearMissInviato.fromJson(Map<String, dynamic> json) =>
      NearMissInviato(
        id: json['id'] as int,
        numero: json['numero'] as int? ?? 0,
        sede: json['sede'] as String? ?? '',
        dataEvento: json['data_evento'] as String? ?? '',
        causa: json['causa'] as String? ?? '',
        stato: json['stato'] as String? ?? 'nuova',
      );

  final int id;
  final int numero;
  final String sede;
  final String dataEvento;
  final String causa;
  final String stato;

  String get statoEtichetta => switch (stato) {
    'in_analisi' => 'In analisi',
    'chiusa' => 'Chiusa',
    _ => 'Ricevuta',
  };
}

/// What the near-miss form needs: the sites where the preposto works, the
/// causes, the risk and origin choices, and the last reports he sent.
class DatiNearMiss {
  DatiNearMiss({
    required this.sedi,
    required this.casistiche,
    required this.rischi,
    required this.origini,
    required this.inviate,
    required this.segnalatore,
    required this.oggi,
    required this.fotoMax,
  });

  factory DatiNearMiss.fromJson(Map<String, dynamic> json) {
    List<T> lista<T>(String chiave, T Function(Map<String, dynamic>) da) => [
      for (final e in json[chiave] as List? ?? const [])
        da(e as Map<String, dynamic>),
    ];
    return DatiNearMiss(
      sedi: lista('sedi', SedeNearMiss.fromJson),
      casistiche: lista('casistiche', CasisticaNearMiss.fromJson),
      rischi: lista('rischi', VoceNearMiss.fromJson),
      origini: lista('origini', VoceNearMiss.fromJson),
      inviate: lista('inviate', NearMissInviato.fromJson),
      segnalatore: json['segnalatore'] as String? ?? '',
      oggi: json['oggi'] as String? ?? '',
      fotoMax: json['foto_max'] as int? ?? 5,
    );
  }

  final List<SedeNearMiss> sedi;
  final List<CasisticaNearMiss> casistiche;
  final List<VoceNearMiss> rischi;
  final List<VoceNearMiss> origini;
  final List<NearMissInviato> inviate;
  final String segnalatore;
  final String oggi;
  final int fotoMax;
}

/// A near-miss report as filled in the app, ready to be sent.
class NearMissDaInviare {
  NearMissDaInviare({
    required this.cantiereId,
    required this.dataEvento,
    required this.descrizione,
    required this.azioniImmediate,
    required this.rischi,
    required this.origini,
    this.casisticaId,
    this.causaAltro = '',
    this.punto = '',
    this.origineAltro = '',
    this.foto = const [],
  });

  final int cantiereId;
  final String dataEvento;
  final String descrizione;
  final String azioniImmediate;
  final List<String> rischi;
  final List<String> origini;
  final int? casisticaId;
  final String causaAltro;
  final String punto;
  final String origineAltro;
  final List<File> foto;
}

/// A non-conformity assigned to the preposto (D-285, SC4): he sees it in the
/// «Check» tab and resolves it with text and photos, as on the site.
class NcAssegnata {
  NcAssegnata({
    required this.id,
    required this.numero,
    required this.domanda,
    required this.sede,
    required this.stato,
    required this.statoRegistro,
    this.risposta,
    this.nota,
    this.gravita,
    this.termine,
    this.risoltaIl,
    this.risoluzione,
    this.foto = const [],
  });

  factory NcAssegnata.fromJson(Map<String, dynamic> json) => NcAssegnata(
    id: json['id'] as int,
    numero: json['numero'] as String? ?? '',
    domanda: json['domanda'] as String? ?? '',
    sede: (json['sede'] as Map<String, dynamic>?)?['nome'] as String? ?? '',
    stato: json['stato'] as String? ?? 'aperta',
    statoRegistro: json['stato_registro'] as String? ?? 'aperta',
    risposta: json['risposta'] as String?,
    nota: json['nota'] as String?,
    gravita: json['gravita'] as String?,
    termine: json['termine'] as String?,
    risoltaIl: json['risolta_il'] as String?,
    risoluzione: json['risoluzione'] as String?,
    foto: [for (final f in json['foto'] as List? ?? const []) f as int],
  );

  final int id;
  final String numero;
  final String domanda;
  final String sede;
  final String stato;

  /// aperta · scaduta (past the deadline) · risolta · chiusa
  final String statoRegistro;
  final String? risposta;
  final String? nota;
  final String? gravita;
  final String? termine;
  final String? risoltaIl;
  final String? risoluzione;

  /// the photos of the check answer that opened it
  final List<int> foto;

  bool get scaduta => statoRegistro == 'scaduta';
}
