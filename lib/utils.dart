import 'dart:async';
import 'dart:math';

import 'package:geolocator/geolocator.dart';

class PosizioneException implements Exception {
  PosizioneException(this.message, {this.apriImpostazioni = false});
  final String message;
  final bool apriImpostazioni;

  @override
  String toString() => message;
}

/// GPS is mandatory for certification: every failure becomes a clear message.
Future<Position> rilevaPosizione() async {
  if (!await Geolocator.isLocationServiceEnabled()) {
    throw PosizioneException(
      'La localizzazione del telefono è spenta: attivala per certificare.',
    );
  }
  var permesso = await Geolocator.checkPermission();
  if (permesso == LocationPermission.denied) {
    permesso = await Geolocator.requestPermission();
  }
  if (permesso == LocationPermission.deniedForever) {
    throw PosizioneException(
      'Accesso alla posizione negato. Abilitalo nelle impostazioni dell\'app per certificare.',
      apriImpostazioni: true,
    );
  }
  if (permesso == LocationPermission.denied ||
      permesso == LocationPermission.unableToDetermine) {
    throw PosizioneException(
      'Senza posizione GPS non è possibile certificare.',
    );
  }
  try {
    return await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        timeLimit: Duration(seconds: 20),
      ),
    );
  } on TimeoutException {
    throw PosizioneException(
      'Posizione non rilevata in tempo. Riprova, possibilmente all\'aperto.',
    );
  }
}

String nomeEvidenza(DateTime d, String estensione) {
  String due(int n) => n.toString().padLeft(2, '0');
  return 'evidenza-${d.year}${due(d.month)}${due(d.day)}-${due(d.hour)}${due(d.minute)}${due(d.second)}.$estensione';
}

String formattaMb(int byte) => '${(byte / 1024 / 1024).toStringAsFixed(1)} MB';

/// Longest recording that stays under [maxBytes] at the target bitrates,
/// with a safety margin because the real bitrate fluctuates.
Duration durataMassimaVideo(int maxBytes, int videoBitrate, int audioBitrate) {
  final secondi = (maxBytes * 8 * 0.85) / (videoBitrate + audioBitrate);
  return Duration(seconds: secondi.floor());
}

String formattaDurata(Duration d) {
  final m = d.inMinutes.toString().padLeft(2, '0');
  final s = (d.inSeconds % 60).toString().padLeft(2, '0');
  return '$m:$s';
}

/// A random UUID (version 4): the code of one opened check form (D-283).
/// The server keeps one check per code, so sending again is harmless.
String nuovaChiaveInvio([Random? caso]) {
  final r = caso ?? Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40; // version 4
  b[8] = (b[8] & 0x3f) | 0x80; // RFC 4122 variant
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}
