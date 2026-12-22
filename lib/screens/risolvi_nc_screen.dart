import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../api/api_client.dart';
import '../api/models.dart';
import '../config.dart';
import '../sessione.dart';
import '../utils.dart';
import '../widgets.dart';

/// Resolving a non-conformity assigned to the preposto (D-285, SC4): what was
/// done (required) and up to 3 photos, certified with SecurEvidence when the
/// family has it. Same rules as the site: the check does not change, the
/// resolution is added with the date and his name. Pops an [EsitoInvioCheck].
class RisolviNcScreen extends StatefulWidget {
  const RisolviNcScreen({super.key, required this.nc});

  final NcAssegnata nc;

  @override
  State<RisolviNcScreen> createState() => _RisolviNcScreenState();
}

class _RisolviNcScreenState extends State<RisolviNcScreen> {
  static const _maxFoto = 3;

  final _testo = TextEditingController();
  final List<File> _foto = [];
  bool _certifica = false;
  bool _invio = false;
  String? _errore;

  @override
  void dispose() {
    _testo.dispose();
    super.dispose();
  }

  Future<void> _aggiungiFoto() async {
    if (_foto.length >= _maxFoto) return;
    try {
      final foto = await ImagePicker().pickImage(
        source: ImageSource.camera,
        maxWidth: 2400,
        imageQuality: 85,
      );
      if (foto != null && mounted) setState(() => _foto.add(File(foto.path)));
    } on Exception {
      setState(
        () => _errore =
            'Non riesco ad aprire la fotocamera. Controlla il permesso.',
      );
    }
  }

  Future<void> _invia() async {
    if (_testo.text.trim().isEmpty) {
      setState(() => _errore = 'Scrivi cosa è stato fatto per risolverla.');
      return;
    }
    setState(() {
      _invio = true;
      _errore = null;
    });
    final api = SessioneScope.read(context).api;
    try {
      double? lat, lon, accuratezza;
      final certifica = _certifica && _foto.isNotEmpty;
      if (certifica) {
        final p = await rilevaPosizione();
        lat = p.latitude;
        lon = p.longitude;
        accuratezza = p.accuracy;
      }
      final esito = await api.risolviNc(
        id: widget.nc.id,
        risoluzione: _testo.text.trim(),
        foto: _foto,
        certifica: certifica,
        lat: lat,
        lon: lon,
        accuratezza: accuratezza,
      );
      if (mounted) Navigator.of(context).pop(esito);
    } on PosizioneException catch (e) {
      if (mounted) setState(() => _errore = e.message);
    } on SessioneScadutaException {
      // Handled by the session listener.
    } on ApiException catch (e) {
      if (mounted) setState(() => _errore = e.message);
    } finally {
      if (mounted) setState(() => _invio = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final nc = widget.nc;
    final conEvidence =
        SessioneScope.read(context).utente?.haCertificazione ?? false;
    return Scaffold(
      appBar: AppBar(title: Text('Risolvi ${nc.numero}')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Problema(nc: nc),
              const SizedBox(height: 20),
              TextField(
                controller: _testo,
                onChanged: (_) {
                  if (_errore != null) setState(() => _errore = null);
                },
                minLines: 3,
                maxLines: 8,
                maxLength: 2000,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Cosa è stato fatto',
                  hintText: 'Per esempio: «Estintore sostituito e verificato il giorno dopo»',
                  border: OutlineInputBorder(),
                  alignLabelWithHint: true,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (var i = 0; i < _foto.length; i++)
                    Stack(
                      clipBehavior: Clip.none,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: Image.file(
                            _foto[i],
                            width: 80,
                            height: 80,
                            fit: BoxFit.cover,
                          ),
                        ),
                        Positioned(
                          top: -10,
                          right: -10,
                          child: IconButton.filledTonal(
                            iconSize: 16,
                            visualDensity: VisualDensity.compact,
                            tooltip: 'Togli la foto ${i + 1}',
                            onPressed: () => setState(() => _foto.removeAt(i)),
                            icon: const Icon(Icons.close),
                          ),
                        ),
                      ],
                    ),
                  if (_foto.length < _maxFoto)
                    OutlinedButton.icon(
                      onPressed: _invio ? null : _aggiungiFoto,
                      icon: const Icon(Icons.photo_camera_outlined),
                      label: Text(
                        _foto.isEmpty
                            ? 'Aggiungi una foto (facoltativa)'
                            : 'Un\'altra foto',
                      ),
                    ),
                ],
              ),
              if (conEvidence && _foto.isNotEmpty) ...[
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _certifica,
                  onChanged: _invio
                      ? null
                      : (v) => setState(() => _certifica = v),
                  title: const Text('Certifica le foto con SecurEvidence'),
                  subtitle: Text(
                    'Data certa e posizione: prova che il problema è stato risolto '
                    '(${_foto.length == 1 ? 'una marca' : '${_foto.length} marche'}).',
                  ),
                ),
              ],
              if (_errore != null) ...[
                const SizedBox(height: 12),
                BoxMessaggio(testo: _errore!),
              ],
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _invio ? null : _invia,
                icon: _invio
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.check_circle_outline),
                label: const Text('Segna come risolta'),
              ),
              const SizedBox(height: 8),
              const Text(
                'Il check non cambia: la risoluzione si aggiunge, con la data e il tuo nome.',
                style: TextStyle(color: Color(0xFF64748B), fontSize: 13),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What is wrong: the question, the answer, the deadline and the photos of
/// the check that opened it.
class _Problema extends StatelessWidget {
  const _Problema({required this.nc});

  final NcAssegnata nc;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.only(left: 12),
      decoration: const BoxDecoration(
        border: Border(left: BorderSide(color: kErrore, width: 4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${nc.numero}${nc.gravita != null ? ', gravità ${nc.gravita}' : ''} · ${nc.sede}',
            style: const TextStyle(color: Color(0xFF64748B), fontSize: 13),
          ),
          const SizedBox(height: 4),
          Text(
            nc.domanda,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
          ),
          const SizedBox(height: 2),
          Text(
            'Risposta: ${nc.risposta ?? '—'}${nc.nota != null ? '. Nota: ${nc.nota}' : ''}',
            style: const TextStyle(color: kErrore),
          ),
          const SizedBox(height: 2),
          Text(
            terminaNc(nc),
            style: TextStyle(
              color: nc.scaduta ? kErrore : const Color(0xFF64748B),
              fontWeight: nc.scaduta ? FontWeight.w600 : null,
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
    );
  }
}

/// «Entro il 24/12/2026», «Scaduta il …» or «Senza termine».
String terminaNc(NcAssegnata nc) {
  final t = nc.termine;
  if (t == null) return 'Senza termine';
  final p = t.split('-');
  final data = p.length == 3 ? '${p[2]}/${p[1]}/${p[0]}' : t;
  return nc.scaduta ? 'Scaduta il $data' : 'Entro il $data';
}

/// A photo of the check that opened the non-conformity (private: it needs the
/// token), tapped to see it big.
class FotoNc extends StatefulWidget {
  const FotoNc({super.key, required this.id});

  final int id;

  @override
  State<FotoNc> createState() => _FotoNcState();
}

class _FotoNcState extends State<FotoNc> {
  Future<File>? _file;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _file ??= SessioneScope.read(context).api.fotoNc(widget.id);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<File>(
      future: _file,
      builder: (context, snap) {
        final file = snap.data;
        return GestureDetector(
          onTap: file == null
              ? null
              : () => showDialog<void>(
                  context: context,
                  builder: (_) => Dialog(
                    backgroundColor: Colors.black,
                    insetPadding: EdgeInsets.zero,
                    child: InteractiveViewer(child: Image.file(file)),
                  ),
                ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              width: 64,
              height: 64,
              child: file != null
                  ? Image.file(file, fit: BoxFit.cover)
                  : Container(
                      color: const Color(0xFFE2E8F0),
                      child: snap.hasError
                          ? const Icon(Icons.broken_image_outlined)
                          : null,
                    ),
            ),
          ),
        );
      },
    );
  }
}
