import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../api/api_client.dart';
import '../api/models.dart';
import '../check_offline.dart';
import '../config.dart';
import '../sessione.dart';
import '../utils.dart';
import '../widgets.dart';
import 'check_widgets.dart';

/// Fills a SecurCheck check (D-204): big answers to tap, the non-conformity in
/// red with its seriousness, a note and photos that appear when the template
/// asks for them, signatures, attendance and hours, the verified company and
/// the position if the phone gives it (optional). The server checks again.
///
/// Without network (D-285, SC6) the form comes from the package on the phone
/// and «Invia» puts the check in the queue; every answer is saved as a draft,
/// found again after closing the app.
class CompilaCheckScreen extends StatefulWidget {
  const CompilaCheckScreen({
    super.key,
    required this.pianificazioneId,
    required this.sede,
    this.bozza,
  });

  final int pianificazioneId;
  final String sede;

  /// «Riprendi»: the draft to go on with, on the template version it had.
  final BozzaCheck? bozza;

  @override
  State<CompilaCheckScreen> createState() => _CompilaCheckScreenState();
}

class _CompilaCheckScreenState extends State<CompilaCheckScreen> {
  final _scroll = ScrollController();
  final _risposte = <String, RispostaDaInviare>{};

  /// One code for this form (D-283), the same at every attempt.
  late final String _chiaveInvio =
      widget.bozza?.chiaveInvio ?? nuovaChiaveInvio();
  ModuloCheck? _modulo;
  int? _impresa;

  /// The form comes from the package: no network when it was opened.
  bool _dalPacchetto = false;

  /// Sent or queued: the draft is not saved again.
  bool _chiuso = false;
  Timer? _timerBozza;
  late CheckOffline _offline;

  /// A finger is on a signature pad: the form stops scrolling meanwhile.
  bool _disegna = false;
  String? _erroreCaricamento;
  List<String> _errori = const [];
  bool _invio = false;
  double? _lat;
  double? _lon;
  double? _accuratezza;

  @override
  void initState() {
    super.initState();
    _offline = SessioneScope.read(context).offline;
    final bozza = widget.bozza;
    if (bozza != null) {
      _modulo = bozza.modulo;
      _risposte.addAll(bozza.risposte);
      _impresa = bozza.aziendaId;
    } else {
      _carica();
    }
    _rilevaPosizione();
  }

  @override
  void dispose() {
    // leaving half-way: the draft is saved now, not lost
    if (_timerBozza?.isActive ?? false) {
      _timerBozza!.cancel();
      _salvaBozza();
    }
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _carica() async {
    setState(() => _erroreCaricamento = null);
    try {
      final modulo = await SessioneScope.read(context).api
          .moduloCheck(widget.pianificazioneId);
      if (mounted) {
        setState(() {
          _modulo = modulo;
          _dalPacchetto = false;
        });
      }
    } on SessioneScadutaException {
      // Handled by the session listener.
    } on ApiException catch (e) {
      // no network: the form from the package (D-285, SC6)
      final dalPacchetto = e.rete
          ? _offline.moduloDalPacchetto(widget.pianificazioneId)
          : null;
      if (!mounted) return;
      setState(() {
        if (dalPacchetto != null && _modulo == null) {
          _modulo = dalPacchetto;
          _dalPacchetto = true;
        } else if (_modulo == null) {
          _erroreCaricamento = e.rete && !_offline.haPacchetto
              ? '${e.message}\nPer compilare senza rete apri l\'app almeno una volta con la rete: scarica i check dei prossimi 7 giorni.'
              : e.message;
        }
      });
    }
  }

  /// An answer changed: redraw and save the draft a moment later.
  void _cambia(VoidCallback f) {
    setState(f);
    _programmaBozza();
  }

  void _programmaBozza() {
    if (_chiuso) return;
    _timerBozza?.cancel();
    _timerBozza = Timer(const Duration(milliseconds: 500), _salvaBozza);
  }

  Future<void> _salvaBozza() async {
    final modulo = _modulo;
    if (_chiuso || modulo == null) return;
    if (_date == 0) {
      await _offline.eliminaBozza(widget.pianificazioneId);
      return;
    }
    await _offline.salvaBozza(
      BozzaCheck(
        modulo: modulo,
        chiaveInvio: _chiaveInvio,
        risposte: {
          for (final e in _risposte.entries)
            e.key: RispostaDaInviare(
              risposta: e.value.risposta,
              nota: e.value.nota,
              foto: [...e.value.foto],
            ),
        },
        aziendaId: _impresa,
        aggiornataIl: DateTime.now(),
      ),
    );
  }

  /// The position is optional for the checks: if it is not there, no problem.
  Future<void> _rilevaPosizione() async {
    try {
      final p = await rilevaPosizione();
      if (mounted) {
        setState(() {
          _lat = p.latitude;
          _lon = p.longitude;
          _accuratezza = p.accuracy;
        });
      }
    } on PosizioneException {
      // No position: the check goes without.
    }
  }

  RispostaDaInviare _di(DomandaCheck d) =>
      _risposte.putIfAbsent(d.chiave, RispostaDaInviare.new);

  bool _nonConforme(DomandaCheck d) {
    final scelta = _risposte[d.chiave]?.risposta;
    return d.opzioni.any((o) => o.testo == scelta && o.nonConforme);
  }

  int get _date => _risposte.values
      .where((r) => r.risposta.isNotEmpty || r.foto.isNotEmpty)
      .length;

  /// Conditional questions (D-285, SC2): the ones shown with the answers
  /// given so far. Answers of a question that disappears stay here (it gets
  /// them back if it reappears) but are not sent.
  Set<String> _viste(ModuloCheck modulo) => modulo.visibili({
    for (final e in _risposte.entries) e.key: e.value.risposta,
  });

  Future<void> _aggiungiFoto(DomandaCheck d, ModuloCheck modulo) async {
    final r = _di(d);
    if (r.foto.length >= modulo.fotoPerDomanda) return;
    try {
      final foto = await ImagePicker().pickImage(
        source: ImageSource.camera,
        maxWidth: 2400,
        imageQuality: 85,
      );
      if (foto == null) return;
      final file = File(foto.path);
      if (await file.length() > modulo.fotoMb * 1024 * 1024) {
        _messaggio('La foto supera i ${modulo.fotoMb} MB.');
        return;
      }
      // kept with the draft at once: the camera's file may vanish
      final tenuta = await _offline.conservaFoto(widget.pianificazioneId, file);
      if (mounted) _cambia(() => r.foto.add(tenuta));
    } on Exception {
      _messaggio('Non riesco ad aprire la fotocamera. Controlla il permesso.');
    }
  }

  void _messaggio(String testo) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(testo)));
  }

  Future<void> _invia(ModuloCheck modulo) async {
    setState(() {
      _invio = true;
      _errori = const [];
    });
    // the hour of the check is when «Invia» is pressed (D-285, SC5)
    final il = DateTime.now();
    final risposte = {
      for (final e in _risposte.entries)
        if (_viste(modulo).contains(e.key)) e.key: e.value,
    };
    final aziendaId = modulo.imprese.any((i) => i.id == _impresa)
        ? _impresa
        : null;
    final errore = _controllaPrima(modulo);
    if (errore.isNotEmpty) {
      setState(() {
        _errori = errore;
        _invio = false;
      });
      _suInCima();
      return;
    }
    final api = SessioneScope.read(context).api;
    try {
      if (await _offline.senzaRete()) {
        await _accoda(modulo, risposte, aziendaId, il);
        return;
      }
      final esito = await api.inviaCheck(
        modulo: modulo,
        risposte: risposte,
        chiaveInvio: _chiaveInvio,
        aziendaId: aziendaId,
        compilatoIl: il,
        lat: _lat,
        lon: _lon,
        accuratezza: _accuratezza,
      );
      _chiuso = true;
      _timerBozza?.cancel();
      await _offline.eliminaBozza(widget.pianificazioneId);
      if (mounted) Navigator.of(context).pop(esito);
    } on SessioneScadutaException {
      // Handled by the session listener.
    } on ApiException catch (e) {
      if (!mounted) return;
      // the network dropped: the check waits on the phone (D-285, SC6)
      if (e.rete) {
        await _accoda(modulo, risposte, aziendaId, il);
        return;
      }
      setState(
        () => _errori = e.dettagli.isNotEmpty ? e.dettagli : [e.message],
      );
      // The template changed meanwhile: reload it (the answers stay).
      if (e.message.contains('ricarica')) _carica();
      _suInCima();
    } finally {
      if (mounted) setState(() => _invio = false);
    }
  }

  void _suInCima() {
    if (_scroll.hasClients) {
      _scroll.animateTo(
        0,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }
  }

  Future<void> _accoda(
    ModuloCheck modulo,
    Map<String, RispostaDaInviare> risposte,
    int? aziendaId,
    DateTime il,
  ) async {
    await _offline.accoda(
      modulo: modulo,
      risposte: risposte,
      chiaveInvio: _chiaveInvio,
      compilatoIl: il,
      aziendaId: aziendaId,
      lat: _lat,
      lon: _lon,
      accuratezza: _accuratezza,
    );
    _chiuso = true;
    _timerBozza?.cancel();
    await _offline.eliminaBozza(widget.pianificazioneId);
    if (mounted) {
      Navigator.of(context).pop(
        EsitoInvioCheck(
          messaggio: 'Senza rete: il check è salvato nel telefono e partirà da solo quando torna la rete.',
          inCoda: true,
        ),
      );
    }
  }

  /// Without network the server cannot say what is missing: the same rules
  /// as `Compilazione::controlla` for what can be checked here (an answer to
  /// the required questions, the note and the photo of a non-conformity, a
  /// signature with its name). The server checks again on arrival.
  List<String> _controllaPrima(ModuloCheck modulo) {
    final viste = _viste(modulo);
    final errori = <String>[];
    var n = 0;
    for (final s in modulo.sezioni) {
      for (final d in s.domande) {
        n++;
        if (!viste.contains(d.chiave)) continue;
        final r = _risposte[d.chiave] ?? RispostaDaInviare();
        final dove = 'Domanda $n';
        final nc = _nonConforme(d);
        switch (d.tipo) {
          case 'scelta':
            if (r.risposta.isEmpty && d.obbligatoria) {
              errori.add('$dove: scegli una risposta.');
            }
            if (DomandaCheck.serve(d.nota, nc) == 'obbligatoria' &&
                r.nota.trim().isEmpty) {
              errori.add(
                nc
                    ? '$dove: risposta non conforme, scrivi una nota.'
                    : '$dove: scrivi una nota.',
              );
            }
            if (DomandaCheck.serve(d.foto, nc) == 'obbligatoria' &&
                r.foto.isEmpty) {
              errori.add(
                nc
                    ? '$dove: risposta non conforme, aggiungi una foto.'
                    : '$dove: aggiungi una foto.',
              );
            }
          case 'foto':
            if (d.obbligatoria && r.foto.isEmpty) {
              errori.add('$dove: aggiungi una foto.');
            }
          case 'firma':
            if (d.obbligatoria && (r.risposta.isEmpty || r.foto.isEmpty)) {
              errori.add('$dove: scrivi il nome e fai firmare.');
            }
          default:
            if (d.obbligatoria && r.risposta.trim().isEmpty) {
              errori.add('$dove: rispondi alla domanda.');
            }
        }
      }
    }
    return errori;
  }

  @override
  Widget build(BuildContext context) {
    final modulo = _modulo;
    // leaving half-way keeps the draft (saved in dispose): no question
    return PopScope(
      canPop: !_invio,
      child: Scaffold(
        appBar: AppBar(title: Text(modulo?.modello ?? widget.sede)),
        body: modulo == null
            ? _erroreCaricamento != null
                  ? StatoVuoto(
                      icona: Icons.cloud_off_outlined,
                      titolo: 'Non riesco ad aprire il check',
                      testo: _erroreCaricamento,
                      azione: FilledButton(
                        onPressed: _carica,
                        child: const Text('Riprova'),
                      ),
                    )
                  : const Center(child: CircularProgressIndicator())
            : _form(modulo),
        bottomNavigationBar: modulo == null ? null : _barra(modulo),
      ),
    );
  }

  Widget _form(ModuloCheck modulo) {
    final viste = _viste(modulo);
    // the number of a question is its place in the template (the server's
    // errors use it), also when some questions are hidden
    final numeri = <String, int>{};
    for (final s in modulo.sezioni) {
      for (final d in s.domande) {
        numeri[d.chiave] = numeri.length + 1;
      }
    }
    // A column in a scroll view, not a ListView: a ListView rebuilds the
    // questions that scroll off screen, and what was typed in them (or the
    // strokes of a signature) would vanish from sight. A check has at most
    // 150 questions: keeping them all built is cheap.
    return SingleChildScrollView(
      controller: _scroll,
      physics: _disegna ? const NeverScrollableScrollPhysics() : null,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            modulo.sede,
            style: const TextStyle(color: Color(0xFF64748B), fontSize: 15),
          ),
          const SizedBox(height: 12),
          if (_dalPacchetto) ...[
            const BoxMessaggio(
              tipo: TipoMessaggio.info,
              testo: 'Sei senza rete: compili dal pacchetto salvato nel telefono. Quando premi «Invia» il check resta nel telefono e parte da solo quando torna la rete.',
            ),
            const SizedBox(height: 12),
          ],
          if (widget.bozza != null && _date > 0) ...[
            Text(
              'Riprendi da dove eri rimasto: le risposte sono quelle salvate alle ${_ora(widget.bozza!.aggiornataIl)}.',
              style: const TextStyle(color: Color(0xFF64748B)),
            ),
            const SizedBox(height: 12),
          ],
          if (modulo.imprese.isNotEmpty) ...[
            DropdownButtonFormField<int?>(
              initialValue: _impresa,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Impresa verificata (facoltativa)',
                border: OutlineInputBorder(),
              ),
              items: [
                const DropdownMenuItem<int?>(
                  value: null,
                  child: Text('Nessuna in particolare'),
                ),
                for (final i in modulo.imprese)
                  DropdownMenuItem<int?>(
                    value: i.id,
                    child: Text(i.nome, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (v) => _cambia(() => _impresa = v),
            ),
            const SizedBox(height: 12),
          ],
          if (_errori.isNotEmpty) ...[
            BoxMessaggio(
              testo: _errori.length == 1
                  ? _errori.first
                  : 'Da sistemare prima di inviare:\n${_errori.map((e) => '• $e').join('\n')}',
            ),
            const SizedBox(height: 12),
          ],
          for (final s in modulo.sezioni)
            if (s.domande.any((d) => viste.contains(d.chiave))) ...[
              if (s.titolo != null) ...[
                const SizedBox(height: 8),
                Text(s.titolo!, style: Theme.of(context).textTheme.titleLarge),
                const Divider(thickness: 2, color: Color(0xFF0F172A)),
              ],
              for (final d in s.domande)
                if (viste.contains(d.chiave)) ...[
                  _domanda(d, numeri[d.chiave]!, modulo),
                  const SizedBox(height: 18),
                ],
            ],
        ],
      ),
    );
  }

  Widget _domanda(DomandaCheck d, int numero, ModuloCheck modulo) {
    final r = _di(d);
    final nc = _nonConforme(d);
    final nota = d.tipo == 'scelta' ? DomandaCheck.serve(d.nota, nc) : 'no';
    final foto = d.tipo == 'foto'
        ? (d.obbligatoria ? 'obbligatoria' : 'facoltativa')
        : d.tipo == 'scelta'
        ? DomandaCheck.serve(d.foto, nc)
        : 'no';
    return Container(
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(
            width: 4,
            color: nc ? kErrore : const Color(0xFFCBD5E1),
          ),
        ),
      ),
      padding: const EdgeInsets.only(left: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: '$numero. ',
                  style: const TextStyle(color: Color(0xFF64748B)),
                ),
                TextSpan(text: d.testo),
                if (!d.obbligatoria)
                  const TextSpan(
                    text: '  facoltativa',
                    style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                  ),
              ],
            ),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          if (d.aiuto != null) ...[
            const SizedBox(height: 2),
            Text(d.aiuto!, style: const TextStyle(color: Color(0xFF64748B))),
          ],
          const SizedBox(height: 8),
          if (d.tipo == 'scelta')
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [for (final o in d.opzioni) _scelta(d, o, r)],
            ),
          if (d.tipo == 'testo')
            TextFormField(
              initialValue: r.risposta,
              minLines: d.righe == 3 ? 3 : 1,
              maxLines: d.righe == 3 ? 6 : 1,
              maxLength: d.righe == 3 ? 2000 : 300,
              onChanged: (v) => _cambia(() => r.risposta = v.trim()),
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                counterText: '',
              ),
            ),
          if (d.tipo == 'ore')
            Row(
              children: [
                SizedBox(
                  width: 120,
                  child: TextFormField(
                    initialValue: r.risposta,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (v) => _cambia(() => r.risposta = v.trim()),
                    decoration: const InputDecoration(
                      hintText: 'es. 1 o 0,5',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                const Text('ore'),
              ],
            ),
          if (d.tipo == 'presenze')
            PresenzeCheck(
              valore: r.risposta,
              squadra: modulo.squadra,
              onCambia: (v) => _cambia(() => r.risposta = v),
            ),
          if (d.tipo == 'firma')
            FirmaCheck(
              nome: r.risposta,
              haFirma: r.foto.isNotEmpty,
              onNome: (v) => _cambia(() => r.risposta = v),
              onFirma: (f) async {
                final tenuta = f == null
                    ? null
                    : await _offline.conservaFoto(widget.pianificazioneId, f);
                if (!mounted) return;
                _cambia(() {
                  r.foto.clear();
                  if (tenuta != null) r.foto.add(tenuta);
                });
              },
              onDisegna: (v) => setState(() => _disegna = v),
            ),
          if (nota != 'no') ...[
            const SizedBox(height: 8),
            TextFormField(
              initialValue: r.nota,
              minLines: 2,
              maxLines: 5,
              maxLength: 2000,
              onChanged: (v) {
                r.nota = v;
                _programmaBozza();
              },
              decoration: InputDecoration(
                hintText: nota == 'obbligatoria'
                    ? (nc
                          ? 'Descrivi la non conformità (obbligatoria)'
                          : 'Nota (obbligatoria)')
                    : 'Nota (facoltativa)',
                border: const OutlineInputBorder(),
                counterText: '',
              ),
            ),
          ],
          if (foto != 'no') ...[
            const SizedBox(height: 8),
            _fotoRiga(d, r, modulo, foto == 'obbligatoria'),
            if (d.certifica) ...[
              const SizedBox(height: 4),
              const Text(
                'Le foto di questa domanda si certificano con SecurEvidence '
                '(data certa e posizione): tieni attiva la posizione del telefono.',
                style: TextStyle(color: Color(0xFF64748B), fontSize: 13),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _scelta(DomandaCheck d, OpzioneCheck o, RispostaDaInviare r) {
    final scelto = r.risposta == o.testo;
    final colore = o.nonConforme ? kErrore : kBrand;
    // the seriousness of a non-conformity (D-268): A moderate … D very serious
    final etichetta =
        o.gravita == null ||
            RegExp('(^|[^A-Za-z])${o.gravita}([^A-Za-z]|\$)').hasMatch(o.testo)
        ? o.testo
        : '${o.testo} · ${o.gravita}';
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 88, minHeight: 48),
      child: scelto
          ? FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: colore,
                minimumSize: const Size(88, 48),
              ),
              onPressed: () => _cambia(() => r.risposta = ''),
              child: Text(etichetta),
            )
          : OutlinedButton(
              style: o.nonConforme
                  ? OutlinedButton.styleFrom(foregroundColor: kErrore)
                  : null,
              onPressed: () => _cambia(() => r.risposta = o.testo),
              child: Text(etichetta),
            ),
    );
  }

  Widget _fotoRiga(
    DomandaCheck d,
    RispostaDaInviare r,
    ModuloCheck modulo,
    bool obbligatoria,
  ) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final f in r.foto)
          Stack(
            clipBehavior: Clip.none,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Image.file(f, width: 72, height: 72, fit: BoxFit.cover),
              ),
              Positioned(
                top: -8,
                right: -8,
                child: InkWell(
                  onTap: () => _cambia(() => r.foto.remove(f)),
                  child: const CircleAvatar(
                    radius: 11,
                    backgroundColor: Colors.white,
                    child: Icon(Icons.close, size: 15),
                  ),
                ),
              ),
            ],
          ),
        if (r.foto.length < modulo.fotoPerDomanda)
          OutlinedButton.icon(
            onPressed: () => _aggiungiFoto(d, modulo),
            icon: const Icon(Icons.photo_camera_outlined),
            label: Text(
              obbligatoria
                  ? 'Aggiungi una foto (obbligatoria)'
                  : 'Aggiungi una foto',
            ),
          ),
      ],
    );
  }

  Widget _barra(ModuloCheck modulo) {
    return Material(
      elevation: 8,
      color: Colors.white,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '${_risposte.entries.where((e) => _viste(modulo).contains(e.key) && (e.value.risposta.isNotEmpty || e.value.foto.isNotEmpty)).length} '
                  'di ${_viste(modulo).length} risposte'
                  '${_lat != null ? ', posizione rilevata' : ''}',
                  style: const TextStyle(color: Color(0xFF64748B)),
                ),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: kArancio,
                  foregroundColor: Colors.black,
                  minimumSize: const Size(120, 48),
                ),
                onPressed: _invio ? null : () => _invia(modulo),
                child: _invio
                    ? const SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Invia il check'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _ora(DateTime d) =>
    '${d.hour.toString().padLeft(2, '0')}.${d.minute.toString().padLeft(2, '0')}';
