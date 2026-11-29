import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:pawlife/l10n/active_locale.dart';

void main() {
  tearDown(() => ActiveLocale.choose(null));

  const idiomas = {
    'es': (
      'Paseo en curso',
      'PawLife está registrando tu ruta',
      'Registrando el recorrido del paseo',
      'Se muestra mientras PawLife está registrando un paseo.',
    ),
    'en': (
      'Walk in progress',
      'PawLife is recording your route',
      'Recording your walk',
      'Shown while PawLife is recording a walk.',
    ),
    'pt': (
      'Passeio em andamento',
      'O PawLife está registrando seu trajeto',
      'Registrando o trajeto do passeio',
      'Exibida enquanto o PawLife está registrando um passeio.',
    ),
  };
  for (final entrada in idiomas.entries) {
    test('los textos de la notificación están en ${entrada.key}', () {
      ActiveLocale.choose(Locale(entrada.key));
      final textos = ActiveLocale.strings;

      expect((
        textos.walkNotificationTitle,
        textos.walkNotificationBody,
        textos.walkNotificationRecording,
        textos.walkNotificationChannelDescription,
      ), entrada.value);
    });
  }
}
