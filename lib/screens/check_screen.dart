import 'package:flutter/material.dart';

import '../api/api_client.dart';
import '../api/models.dart';
import '../config.dart';
import '../sessione.dart';
import '../widgets.dart';
import 'check_dettaglio_screen.dart';
import 'compila_check_screen.dart';
import 'risolvi_nc_screen.dart';

/// «Check» tab (SecurGest, D-204): the checks of the preposto's sites, to do
/// first, and the last ones sent. Shown only when the family has the plugin.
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

  @override
  void initState() {
    super.initState();
    _carica();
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
      setState(() {
        _check = risultati[0] as List<CheckDelGiorno>;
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
      if (mounted) setState(() => _errore = e.message);
    } finally {
      if (mounted) setState(() => _caricando = false);
    }
  }

  Future<void> _compila(CheckDelGiorno c) async {
    final esito = await Navigator.of(context).push<EsitoInvioCheck>(
      MaterialPageRoute(
        builder: (_) => CompilaCheckScreen(
          pianificazioneId: c.pianificazioneId,
          sede: c.sede,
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
    final daFare = check.where((c) => c.daFare).length;
    return RefreshIndicator(
      onRefresh: _carica,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [
          if (_errore != null) ...[
            BoxMessaggio(testo: _errore!),
            const SizedBox(height: 12),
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
            _SchedaCheck(check: c, onCompila: () => _compila(c)),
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
  const _SchedaCheck({required this.check, required this.onCompila});

  final CheckDelGiorno check;
  final VoidCallback onCompila;

  String get _stato {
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
    final fare = check.daFare;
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
              child: fare
                  ? FilledButton.icon(
                      onPressed: onCompila,
                      icon: const Icon(Icons.fact_check_outlined),
                      label: const Text('Compila'),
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

/// «16/11/2026 14:57» from an ISO date, in the phone's time zone.
String dataBreve(String iso) {
  final d = DateTime.tryParse(iso)?.toLocal();
  if (d == null) return iso;
  String due(int n) => n.toString().padLeft(2, '0');
  return '${due(d.day)}/${due(d.month)}/${d.year} ${due(d.hour)}:${due(d.minute)}';
}
