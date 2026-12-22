import 'dart:async';

import 'package:flutter/material.dart';

import '../api/api_client.dart';
import '../api/models.dart';
import '../check_offline.dart';
import '../config.dart';
import '../sessione.dart';
import '../widgets.dart';
import 'check_dettaglio_screen.dart';
import 'compila_check_screen.dart';
import 'risolvi_nc_screen.dart';

/// «Check» tab (SecurGest, D-204): the checks of the preposto's sites, to do
/// first, and the last ones sent. Shown only when the family has the plugin.
///
/// Without network (D-285, SC6) the list comes from the package on the phone;
/// on top the checks waiting to be sent and the refused ones; a check left
/// half-way shows «Riprendi».
class CheckTab extends StatefulWidget {
  const CheckTab({super.key});

  @override
  State<CheckTab> createState() => _CheckTabState();
}

class _CheckTabState extends State<CheckTab> {
  List<CheckDelGiorno>? _check;
  List<CheckInviato> _storico = const [];
  // the non-conformities assigned to him (D-285, SC4), at the top
  List<NcAssegnata> _nc = const [];
  String? _errore;
  bool _caricando = true;

  /// The list comes from the package: no network.
  bool _senzaRete = false;
  late CheckOffline _offline;
  int _inCoda = 0;

  @override
  void initState() {
    super.initState();
    _offline = SessioneScope.read(context).offline;
    _inCoda = _offline.coda.length;
    _offline.addListener(_suOffline);
    _carica();
  }

  @override
  void dispose() {
    _offline.removeListener(_suOffline);
    super.dispose();
  }

  /// Queue, drafts or package changed: redraw; a queued check that reached
  /// the server makes the list reload (it is «done» now).
  void _suOffline() {
    if (!mounted) return;
    final n = _offline.coda.length;
    final partiti = n < _inCoda;
    _inCoda = n;
    setState(() {});
    if (partiti) _carica();
  }

  Future<void> _inviaOra() async {
    final n = await _offline.inviaCoda();
    if (!mounted) return;
    _messaggio(
      n > 0
          ? (n == 1 ? '1 check inviato.' : '$n check inviati.')
          : _offline.daInviare > 0
          ? 'Ancora senza rete: i check partono da soli quando torna.'
          : 'Niente da inviare.',
    );
  }

  void _messaggio(String testo) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(testo)));
  }

  Future<void> _carica() async {
    setState(() {
      _caricando = true;
      _errore = null;
    });
    final api = SessioneScope.read(context).api;
    try {
      final risultati = await Future.wait([
        api.check(),
        api.storicoCheck(),
        api.ncAssegnate(),
      ]);
      if (!mounted) return;
      final check = risultati[0] as List<CheckDelGiorno>;
      _offline.ricordaFatti(check);
      // with the network: the waiting checks leave, an old package is renewed
      if (_offline.daInviare > 0) unawaited(_offline.inviaCoda());
      final il = _offline.pacchettoIl;
      if (il == null || DateTime.now().difference(il).inMinutes > 60) {
        unawaited(_offline.aggiornaPacchetto());
      }
      setState(() {
        _senzaRete = false;
        _check = check;
        _storico = risultati[1] as List<CheckInviato>;
        _nc =
            (risultati[2]
                    as ({
                      List<NcAssegnata> daSistemare,
                      List<NcAssegnata> risolte,
                    }))
                .daSistemare;
      });
    } on SessioneScadutaException {
      // Handled by the session listener.
    } on ApiException catch (e) {
      if (!mounted) return;
      // no network: the checks of today from the package (D-285, SC6)
      if (e.rete && _offline.haPacchetto) {
        setState(() {
          _senzaRete = true;
          _check = _offline.checkDelGiorno(DateTime.now());
        });
      } else {
        setState(() => _errore = e.message);
      }
    } finally {
      if (mounted) setState(() => _caricando = false);
    }
  }

  Future<void> _compila(CheckDelGiorno c) async {
    var bozza = _offline.bozza(c.pianificazioneId);
    if (bozza != null) {
      final scelta = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Check lasciato a metà'),
          content: Text(
            'Hai iniziato questo check e l\'hai lasciato alle ${oraBreve(bozza!.aggiornataIl)} del ${giornoBreve(bozza.aggiornataIl)}. Vuoi riprendere da lì o ricominciare da capo?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, 'ricomincia'),
              child: const Text('Ricomincia'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: () => Navigator.pop(context, 'riprendi'),
              child: const Text('Riprendi'),
            ),
          ],
        ),
      );
      if (scelta == null || !mounted) return;
      if (scelta == 'ricomincia') {
        await _offline.eliminaBozza(c.pianificazioneId);
        bozza = null;
      }
    }
    if (!mounted) return;
    final esito = await Navigator.of(context).push<EsitoInvioCheck>(
      MaterialPageRoute(
        builder: (_) => CompilaCheckScreen(
          pianificazioneId: c.pianificazioneId,
          sede: c.sede,
          bozza: bozza,
        ),
      ),
    );
    if (esito != null && mounted) {
      // the photos SecurEvidence could not certify (D-281): the check is
      // saved anyway, the preposto reads why
      final testo = [esito.messaggio, ...esito.avvisi].join('\n');
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(testo),
            duration: Duration(seconds: esito.avvisi.isEmpty ? 4 : 10),
          ),
        );
      _carica();
    }
  }

  Future<void> _risolvi(NcAssegnata nc) async {
    final esito = await Navigator.of(context).push<EsitoInvioCheck>(
      MaterialPageRoute(builder: (_) => RisolviNcScreen(nc: nc)),
    );
    if (esito != null && mounted) {
      final testo = [esito.messaggio, ...esito.avvisi].join('\n');
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(testo),
            duration: Duration(seconds: esito.avvisi.isEmpty ? 4 : 10),
          ),
        );
      _carica();
    }
  }

  Future<void> _eliminaDallaCoda(CheckInCoda c) async {
    final si = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Eliminare il check?'),
        content: const Text(
          'Il check non è arrivato al server e si cancella dal telefono, con le foto. Se serve, rifallo.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Annulla'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: kErrore,
              minimumSize: const Size(0, 44),
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Elimina'),
          ),
        ],
      ),
    );
    if (si == true) await _offline.elimina(c);
  }

  @override
  Widget build(BuildContext context) {
    final check = _check;
    if (check == null) {
      if (_errore != null) {
        return StatoVuoto(
          icona: Icons.cloud_off_outlined,
          titolo: 'Non riesco a caricare i check',
          testo: _errore,
          azione: FilledButton(
            onPressed: _carica,
            child: const Text('Riprova'),
          ),
        );
      }
      return const Center(child: CircularProgressIndicator());
    }
    // a check waiting in the queue is done, only not arrived yet
    final daFare = check
        .where((c) => c.daFare && !_offline.inCoda(c.pianificazioneId))
        .length;
    return RefreshIndicator(
      onRefresh: _carica,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [
          if (_errore != null) ...[
            BoxMessaggio(testo: _errore!),
            const SizedBox(height: 12),
          ],
          if (_senzaRete) ...[
            BoxMessaggio(
              tipo: TipoMessaggio.info,
              testo:
                  'Sei senza rete: i check vengono dal pacchetto salvato ${_quando(_offline.pacchettoIl)}. Quelli che invii restano nel telefono e partono da soli quando torna la rete.',
            ),
            const SizedBox(height: 12),
          ] else if (_offline.pacchettoIl != null) ...[
            Text(
              'Pronti anche senza rete: aggiornati ${_quando(_offline.pacchettoIl)}',
              style: const TextStyle(color: Color(0xFF64748B), fontSize: 13),
            ),
            const SizedBox(height: 10),
          ],
          if (_offline.coda.isNotEmpty) ...[
            _Coda(
              offline: _offline,
              onInviaOra: _inviaOra,
              onRiprova: (c) async {
                await _offline.riprova(c);
              },
              onElimina: _eliminaDallaCoda,
            ),
            const SizedBox(height: 18),
          ],
          if (_nc.isNotEmpty) ...[
            Text(
              _nc.length == 1
                  ? '1 non conformità da sistemare'
                  : '${_nc.length} non conformità da sistemare',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 4),
            const Text(
              'Te le hanno assegnate: scrivi cosa hai fatto e aggiungi le foto.',
              style: TextStyle(color: Color(0xFF64748B)),
            ),
            const SizedBox(height: 12),
            for (final n in _nc) ...[
              _SchedaNc(nc: n, onRisolvi: () => _risolvi(n)),
              const SizedBox(height: 10),
            ],
            const SizedBox(height: 14),
          ],
          Text(
            check.isEmpty
                ? 'Nessun check'
                : daFare == 0
                ? 'Niente da fare per ora'
                : daFare == 1
                ? '1 check da fare'
                : '$daFare check da fare',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          if (check.isEmpty)
            const BoxMessaggio(
              tipo: TipoMessaggio.info,
              testo: 'Non ci sono check per le sedi dove lavori. Se te lo aspettavi, chiedi all\'amministratore di assegnarti alla squadra o di pianificare il check.',
            ),
          for (final c in check) ...[
            _SchedaCheck(
              check: c,
              inCoda: _offline.inCoda(c.pianificazioneId),
              bozzaIl: _offline.bozza(c.pianificazioneId)?.aggiornataIl,
              onCompila: () => _compila(c),
            ),
            const SizedBox(height: 10),
          ],
          if (_storico.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              'I tuoi ultimi check',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            for (final s in _storico)
              _RigaStorico(
                check: s,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => CheckDettaglioScreen(riepilogo: s),
                  ),
                ),
              ),
          ],
          if (_caricando && _check != null)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            ),
        ],
      ),
    );
  }
}

class _SchedaCheck extends StatelessWidget {
  const _SchedaCheck({
    required this.check,
    required this.onCompila,
    this.inCoda = false,
    this.bozzaIl,
  });

  final CheckDelGiorno check;
  final VoidCallback onCompila;

  /// Sent without network, waiting on the phone (D-285, SC6).
  final bool inCoda;

  /// Left half-way: when the draft was last saved.
  final DateTime? bozzaIl;

  String get _stato {
    if (inCoda) return 'Inviato senza rete: parte quando torna la rete.';
    if (bozzaIl != null) {
      return 'Lasciato a metà alle ${oraBreve(bozzaIl!)}: riprendi da lì.';
    }
    if (check.inPausa) return 'In pausa: oggi non serve.';
    if (check.stato == 'non_previsto') return 'Oggi non è previsto.';
    if (check.stato == 'fatto') {
      final nc = check.ultimoNonConformita ?? 0;
      return nc > 0
          ? 'Fatto, con $nc non conformità.'
          : 'Fatto, tutto conforme.';
    }
    return switch (check.frequenza) {
      'settimanale' => 'Da fare questa settimana.',
      // the plan by dates (D-271): due in the month of the chosen date
      'mensile' || 'date' => 'Da fare questo mese.',
      _ => 'Da fare oggi.',
    };
  }

  @override
  Widget build(BuildContext context) {
    final fare = check.daFare && !inCoda;
    final fatto = check.stato == 'fatto';
    final conNc = fatto && (check.ultimoNonConformita ?? 0) > 0;
    final colore = fare
        ? kArancio
        : conNc
        ? kErrore
        : fatto
        ? kOk
        : const Color(0xFF94A3B8);
    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: fare ? kArancio : const Color(0xFFE2E8F0)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  fatto
                      ? (conNc
                            ? Icons.warning_amber_rounded
                            : Icons.check_circle)
                      : Icons.radio_button_unchecked,
                  color: colore,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        check.sede,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                        ),
                      ),
                      if (check.citta != null)
                        Text(
                          check.citta!,
                          style: const TextStyle(color: Color(0xFF64748B)),
                        ),
                      const SizedBox(height: 2),
                      Text('${check.modello}, ${check.domande} domande'),
                      const SizedBox(height: 2),
                      Text(
                        _stato,
                        style: TextStyle(
                          color: fare ? kArancio : const Color(0xFF64748B),
                          fontWeight: fare ? FontWeight.w600 : null,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: fare || bozzaIl != null
                  ? FilledButton.icon(
                      onPressed: onCompila,
                      icon: const Icon(Icons.fact_check_outlined),
                      label: Text(bozzaIl != null ? 'Riprendi' : 'Compila'),
                    )
                  : OutlinedButton(
                      onPressed: onCompila,
                      child: const Text('Compila di nuovo'),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SchedaNc extends StatelessWidget {
  const _SchedaNc({required this.nc, required this.onRisolvi});

  final NcAssegnata nc;
  final VoidCallback onRisolvi;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: kErrore),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.warning_amber_rounded, color: kErrore),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${nc.numero}${nc.gravita != null ? ', gravità ${nc.gravita}' : ''} · ${nc.sede}',
                        style: const TextStyle(color: Color(0xFF64748B)),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        nc.domanda,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                        ),
                      ),
                      Text(
                        'Risposta: ${nc.risposta ?? '—'}${nc.nota != null ? '. Nota: ${nc.nota}' : ''}',
                      ),
                      const SizedBox(height: 2),
                      Text(
                        terminaNc(nc),
                        style: TextStyle(
                          color: nc.scaduta ? kErrore : kArancio,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (nc.foto.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [for (final id in nc.foto) FotoNc(id: id)],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed: onRisolvi,
                icon: const Icon(Icons.check_circle_outline),
                label: const Text('Risolvi'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RigaStorico extends StatelessWidget {
  const _RigaStorico({required this.check, required this.onTap});

  final CheckInviato check;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final nc = check.nonConformita;
    return ListTile(
      onTap: onTap,
      contentPadding: EdgeInsets.zero,
      dense: true,
      leading: Icon(
        nc > 0 ? Icons.warning_amber_rounded : Icons.check_circle_outline,
        color: nc > 0 ? kErrore : kOk,
      ),
      title: Text(check.sede),
      subtitle: Text(
        '${dataBreve(check.compilatoIl)}, ${check.modello}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Text(
        nc > 0 ? '$nc non conformità' : 'conforme',
        style: TextStyle(
          color: nc > 0 ? kErrore : kOk,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// The checks sent without network (D-285, SC6): waiting, or refused by the
/// server with the reason («Da sistemare»), with «Riprova» and «Elimina».
class _Coda extends StatelessWidget {
  const _Coda({
    required this.offline,
    required this.onInviaOra,
    required this.onRiprova,
    required this.onElimina,
  });

  final CheckOffline offline;
  final VoidCallback onInviaOra;
  final ValueChanged<CheckInCoda> onRiprova;
  final ValueChanged<CheckInCoda> onElimina;

  @override
  Widget build(BuildContext context) {
    final attesa = offline.daInviare;
    final rifiutati = offline.coda.length - attesa;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: rifiutati > 0 ? kErrore : kArancio),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                rifiutati > 0
                    ? Icons.error_outline
                    : Icons.cloud_upload_outlined,
                color: rifiutati > 0 ? kErrore : kArancio,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  [
                    if (attesa > 0)
                      attesa == 1
                          ? '1 check da inviare'
                          : '$attesa check da inviare',
                    if (rifiutati > 0)
                      rifiutati == 1
                          ? '1 da sistemare'
                          : '$rifiutati da sistemare',
                  ].join(', '),
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 16,
                  ),
                ),
              ),
              if (attesa > 0)
                TextButton(
                  onPressed: onInviaOra,
                  child: const Text('Invia ora'),
                ),
            ],
          ),
          const SizedBox(height: 4),
          for (final c in offline.coda)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${c.modulo.sede} · ${c.modulo.modello}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  Text(
                    'Compilato il ${giornoBreve(c.compilatoIl)} alle ${oraBreve(c.compilatoIl)}'
                    '${c.daSistemare ? '' : ': in attesa di invio'}',
                    style: const TextStyle(color: Color(0xFF64748B)),
                  ),
                  if (c.daSistemare) ...[
                    Text(
                      'Il server non l\'ha accettato: ${c.motivo}',
                      style: const TextStyle(color: kErrore),
                    ),
                    Wrap(
                      spacing: 8,
                      children: [
                        TextButton(
                          onPressed: () => onRiprova(c),
                          child: const Text('Riprova'),
                        ),
                        TextButton(
                          style: TextButton.styleFrom(foregroundColor: kErrore),
                          onPressed: () => onElimina(c),
                          child: const Text('Elimina'),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

String oraBreve(DateTime d) =>
    '${d.hour.toString().padLeft(2, '0')}.${d.minute.toString().padLeft(2, '0')}';

String giornoBreve(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}';

/// «oggi alle 7.42», «ieri alle 18.10», «il 20/12 alle 9.05».
String _quando(DateTime? d) {
  if (d == null) return '';
  final oggi = DateTime.now();
  final giorno = DateTime(d.year, d.month, d.day);
  final diff = DateTime(
    oggi.year,
    oggi.month,
    oggi.day,
  ).difference(giorno).inDays;
  final quale = diff == 0
      ? 'oggi'
      : diff == 1
      ? 'ieri'
      : 'il ${giornoBreve(d)}';
  return '$quale alle ${oraBreve(d)}';
}

/// «16/11/2026 14:57» from an ISO date, in the phone's time zone.
String dataBreve(String iso) {
  final d = DateTime.tryParse(iso)?.toLocal();
  if (d == null) return iso;
  String due(int n) => n.toString().padLeft(2, '0');
  return '${due(d.day)}/${due(d.month)}/${d.year} ${due(d.hour)}:${due(d.minute)}';
}
