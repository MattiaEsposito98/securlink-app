import 'package:flutter/widgets.dart';

import 'api/api_client.dart';
import 'api/models.dart';
import 'check_offline.dart';

enum StatoSessione { avvio, anonimo, autenticato }

class Sessione extends ChangeNotifier {
  Sessione(this.api, {CheckOffline? offline})
    : offline = offline ?? CheckOffline(api) {
    api.onSessioneScaduta = () {
      // the queue and the drafts stay on the phone: the same account finds
      // them after logging in again
      this.offline.chiudi();
      _utente = null;
      _stato = StatoSessione.anonimo;
      avviso = 'Sessione scaduta: effettua di nuovo l\'accesso.';
      notifyListeners();
    };
    api.onPluginCambiati = aggiornaUtente;
  }

  final SecurlinkApi api;

  /// SecurCheck without network (D-285, SC6): package, queue and drafts.
  final CheckOffline offline;

  StatoSessione _stato = StatoSessione.avvio;
  Utente? _utente;

  /// One-off message for the login screen (e.g. why the user was logged out).
  String? avviso;

  StatoSessione get stato => _stato;
  Utente? get utente => _utente;

  Future<void> avvia() async {
    await api.init();
    if (!api.haSessione) {
      _stato = StatoSessione.anonimo;
    } else {
      // Show the saved profile straight away (works offline too), then
      // refresh it in the background.
      _utente = await api.utenteSalvato();
      _stato = StatoSessione.autenticato;
      await _apriOffline();
      aggiornaUtente();
    }
    notifyListeners();
  }

  Future<void> login(String username, String password) async {
    await api.login(username, password);
    try {
      _utente = await api.me();
    } on ApiException {
      await api.logout();
      rethrow;
    }
    avviso = null;
    _stato = StatoSessione.autenticato;
    await _apriOffline();
    notifyListeners();
    _sincronizzaCheck();
  }

  Future<void> _apriOffline() async {
    final u = _utente;
    if (u == null) return;
    await offline.apri(u.id);
    offline.ascoltaRete();
  }

  /// With SecurCheck: the queued checks leave and the package is refreshed.
  void _sincronizzaCheck() {
    if (_utente?.haSecurgest ?? false) offline.sincronizza();
  }

  Future<void> aggiornaUtente() async {
    try {
      _utente = await api.me();
      notifyListeners();
      // the network is there: at start and every time the app comes back
      _sincronizzaCheck();
    } on SessioneScadutaException {
      // Handled by onSessioneScaduta.
    } on ApiException {
      // Offline: keep the saved profile.
    }
  }

  Future<void> logout() async {
    // «Esci» has warned about checks to send and drafts: they go with it
    await offline.chiudi(cancella: true);
    await api.logout();
    _utente = null;
    _stato = StatoSessione.anonimo;
    notifyListeners();
  }
}

class SessioneScope extends InheritedNotifier<Sessione> {
  const SessioneScope({
    super.key,
    required Sessione sessione,
    required super.child,
  }) : super(notifier: sessione);

  static Sessione of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SessioneScope>()!.notifier!;

  static Sessione read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<SessioneScope>()!.notifier!;
}
