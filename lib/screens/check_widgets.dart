import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../api/models.dart';
import '../config.dart';

/// A signature in the check (D-269, like the signatures at the bottom of the
/// site inspection report): the name of who signs and the signature drawn with
/// a finger. The drawing becomes a PNG, sent as the photo of the question.
/// While the finger is on the pad the form must not scroll: `onDisegna` tells
/// the parent when drawing starts and ends.
class FirmaCheck extends StatefulWidget {
  const FirmaCheck({
    super.key,
    required this.nome,
    required this.haFirma,
    required this.onNome,
    required this.onFirma,
    required this.onDisegna,
  });

  final String nome;
  final bool haFirma;
  final ValueChanged<String> onNome;
  final ValueChanged<File?> onFirma;
  final ValueChanged<bool> onDisegna;

  @override
  State<FirmaCheck> createState() => _FirmaCheckState();
}

class _FirmaCheckState extends State<FirmaCheck> {
  static const _altezza = 160.0;
  final _tratti = <List<Offset>>[];
  late final _nome = TextEditingController(text: widget.nome);
  Size _dimensione = Size.zero;

  @override
  void dispose() {
    _nome.dispose();
    super.dispose();
  }

  void _inizio(Offset p) {
    widget.onDisegna(true);
    setState(() => _tratti.add([p]));
  }

  void _muovi(Offset p) {
    if (_tratti.isEmpty) return;
    final dentro = Offset(
      p.dx.clamp(0, _dimensione.width),
      p.dy.clamp(0, _dimensione.height),
    );
    setState(() => _tratti.last.add(dentro));
  }

  Future<void> _fine() async {
    widget.onDisegna(false);
    widget.onFirma(await _png());
  }

  void _cancella() {
    setState(_tratti.clear);
    widget.onFirma(null);
  }

  /// The drawing as a PNG on a white background, twice the size on screen.
  Future<File?> _png() async {
    if (_tratti.isEmpty || _dimensione.isEmpty) return null;
    const scala = 2.0;
    final registro = ui.PictureRecorder();
    final tela = Canvas(registro)..scale(scala);
    tela.drawRect(Offset.zero & _dimensione, Paint()..color = Colors.white);
    _TrattiPainter(_tratti).paint(tela, _dimensione);
    final immagine = await registro.endRecording().toImage(
      (_dimensione.width * scala).round(),
      (_dimensione.height * scala).round(),
    );
    final dati = await immagine.toByteData(format: ui.ImageByteFormat.png);
    if (dati == null) return null;
    final dir = await getTemporaryDirectory();
    final file = File(
      '${dir.path}/firma-${DateTime.now().microsecondsSinceEpoch}.png',
    );
    return file.writeAsBytes(dati.buffer.asUint8List(), flush: true);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _nome,
          maxLength: 150,
          textCapitalization: TextCapitalization.words,
          onChanged: (v) => widget.onNome(v.trim()),
          decoration: const InputDecoration(
            hintText: 'Nome e cognome di chi firma',
            border: OutlineInputBorder(),
            counterText: '',
          ),
        ),
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (context, vincoli) {
            _dimensione = Size(vincoli.maxWidth, _altezza);
            return Semantics(
              label: 'Spazio per la firma: firma col dito',
              child: Listener(
                onPointerDown: (e) => _inizio(e.localPosition),
                onPointerMove: (e) => _muovi(e.localPosition),
                onPointerUp: (_) => _fine(),
                onPointerCancel: (_) => _fine(),
                child: Container(
                  height: _altezza,
                  // without a width the pad shrinks to its drawing (nothing)
                  // after the first stroke and stops taking the finger
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    border: Border.all(color: const Color(0xFF94A3B8)),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: CustomPaint(
                    painter: _TrattiPainter(_tratti),
                    size: Size.infinite,
                    child: _tratti.isEmpty
                        ? const Center(
                            child: Text(
                              'Firma qui col dito',
                              style: TextStyle(color: Color(0xFF94A3B8)),
                            ),
                          )
                        : null,
                  ),
                ),
              ),
            );
          },
        ),
        Row(
          children: [
            Expanded(
              child: Text(
                widget.haFirma ? 'Firma pronta.' : 'Manca la firma.',
                style: TextStyle(
                  color: widget.haFirma ? kOk : const Color(0xFF64748B),
                ),
              ),
            ),
            TextButton.icon(
              onPressed: _tratti.isEmpty ? null : _cancella,
              icon: const Icon(Icons.undo),
              label: const Text('Rifai la firma'),
            ),
          ],
        ),
      ],
    );
  }
}

class _TrattiPainter extends CustomPainter {
  _TrattiPainter(this.tratti);

  final List<List<Offset>> tratti;

  @override
  void paint(Canvas canvas, Size size) {
    final penna = Paint()
      ..color = const Color(0xFF0F172A)
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    for (final t in tratti) {
      if (t.length == 1) {
        canvas.drawCircle(t.first, 1.4, penna..style = PaintingStyle.fill);
        penna.style = PaintingStyle.stroke;
        continue;
      }
      final path = Path()..moveTo(t.first.dx, t.first.dy);
      for (final p in t.skip(1)) {
        path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(path, penna);
    }
  }

  @override
  bool shouldRepaint(_TrattiPainter old) => true;
}

/// The attendance register of induction and toolbox talks (D-271): tick the
/// workers in today's team and type the others (visitors, self-employed). The
/// answer is one name per line, the company in brackets (D-277), like the web.
class PresenzeCheck extends StatefulWidget {
  const PresenzeCheck({
    super.key,
    required this.valore,
    required this.squadra,
    required this.onCambia,
  });

  final String valore;
  final List<PresenteCheck> squadra;
  final ValueChanged<String> onCambia;

  static List<String> righe(String testo) => testo
      .split('\n')
      .map((n) => n.trim())
      .where((n) => n.isNotEmpty)
      .toList();

  /// Lines typed without «(Company)», «, Company» or «- Company»: their
  /// training hours would go to no company (D-277).
  static int senzaImpresa(String testo) => righe(testo)
      .where((n) => !RegExp(r'\([^()]+\)\s*$|,\s*\S|\s[-–]\s*\S').hasMatch(n))
      .length;

  @override
  State<PresenzeCheck> createState() => _PresenzeCheckState();
}

class _PresenzeCheckState extends State<PresenzeCheck> {
  late final Set<String> _spuntati;
  late final TextEditingController _altri;

  @override
  void initState() {
    super.initState();
    final nomi = righe(widget.valore);
    final diSquadra = {for (final s in widget.squadra) s.riga};
    _spuntati = nomi.where(diSquadra.contains).toSet();
    _altri = TextEditingController(
      text: nomi.where((n) => !diSquadra.contains(n)).join('\n'),
    );
  }

  @override
  void dispose() {
    _altri.dispose();
    super.dispose();
  }

  static const righe = PresenzeCheck.righe;
  static const senzaImpresa = PresenzeCheck.senzaImpresa;

  void _scrivi() {
    final scelti = [
      for (final s in widget.squadra)
        if (_spuntati.contains(s.riga)) s.riga,
    ];
    widget.onCambia([...scelti, ...righe(_altri.text)].join('\n'));
  }

  @override
  Widget build(BuildContext context) {
    final tutti =
        widget.squadra.isNotEmpty &&
        widget.squadra.every((s) => _spuntati.contains(s.riga));
    final mancaImpresa = senzaImpresa(_altri.text);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.squadra.isNotEmpty) ...[
          Row(
            children: [
              Expanded(
                child: Text(
                  'In squadra oggi (${_spuntati.length} di ${widget.squadra.length})',
                  style: const TextStyle(color: Color(0xFF475569)),
                ),
              ),
              TextButton(
                onPressed: () {
                  setState(() {
                    if (tutti) {
                      _spuntati.clear();
                    } else {
                      _spuntati.addAll(widget.squadra.map((s) => s.riga));
                    }
                  });
                  _scrivi();
                },
                child: Text(tutti ? 'Togli tutti' : 'Tutti presenti'),
              ),
            ],
          ),
          for (final s in widget.squadra)
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _spuntati.contains(s.riga),
              title: Text(s.nome),
              subtitle: s.impresa == null ? null : Text(s.impresa!),
              onChanged: (v) {
                setState(() {
                  if (v == true) {
                    _spuntati.add(s.riga);
                  } else {
                    _spuntati.remove(s.riga);
                  }
                });
                _scrivi();
              },
            ),
          const SizedBox(height: 4),
        ],
        TextField(
          controller: _altri,
          minLines: 2,
          maxLines: 6,
          onChanged: (_) {
            setState(() {});
            _scrivi();
          },
          decoration: InputDecoration(
            labelText: widget.squadra.isEmpty
                ? 'Presenti, uno per riga'
                : 'Altri presenti, uno per riga',
            hintText: 'Mario Rossi (Impresa S.r.l.)',
            border: const OutlineInputBorder(),
          ),
        ),
        if (mancaImpresa > 0) ...[
          const SizedBox(height: 4),
          Text(
            '${mancaImpresa == 1 ? 'Una riga è scritta' : '$mancaImpresa righe sono scritte'} '
            'senza impresa. Se non è un lavoratore in anagrafica, scrivila fra '
            'parentesi, come «Mario Rossi (Impresa S.r.l.)», o le ore di '
            'formazione non vanno a nessuna impresa.',
            style: const TextStyle(color: kAmbra, fontSize: 13),
          ),
        ],
      ],
    );
  }
}
