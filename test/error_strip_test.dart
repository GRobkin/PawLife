import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawlife/main.dart';
import 'package:pawlife/preferences/app_preferences.dart';
import 'package:pawlife/services/error_log.dart';
import 'package:provider/provider.dart';

void main() {
  const mensajes = {
    'es': 'Volvé a intentarlo. Si vuelve a pasar, cerrá y abrí la app.',
    'en': 'Try again. If it keeps happening, close and reopen the app.',
    'pt': 'Tente novamente. Se o problema continuar, feche e abra o app.',
  };

  for (final mensaje in mensajes.entries) {
    testWidgets('la franja muestra el mensaje en ${mensaje.key}', (
      tester,
    ) async {
      addTearDown(ErrorLog.clear);
      const detalle = 'Unexpected session failure';

      await tester.pumpWidget(
        ChangeNotifierProvider(
          create: (_) => AppPreferences.memory(locale: Locale(mensaje.key)),
          child: Builder(
            builder: (context) {
              final app = const PawLifeApp().build(context) as MaterialApp;
              // Usa el builder real sin montar AuthGate ni inicializar Firebase.
              return MaterialApp(
                locale: app.locale,
                supportedLocales: app.supportedLocales,
                localizationsDelegates: app.localizationsDelegates,
                builder: app.builder,
                home: const SizedBox.shrink(),
              );
            },
          ),
        ),
      );

      ErrorLog.report(StateError(detalle), null);
      await tester.pump();

      expect(find.textContaining(detalle, findRichText: true), findsNothing);
      expect(find.text(mensaje.value), findsOneWidget);
      expect(ErrorLog.last.value, contains(detalle));
    });
  }
}
