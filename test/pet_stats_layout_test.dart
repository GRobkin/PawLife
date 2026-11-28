// Las tres cifras de la ficha muestran rótulo y detalle completos.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawlife/l10n/app_localizations.dart';
import 'package:pawlife/theme/app_theme.dart';
import 'package:pawlife/views/pet_detail_screen.dart';

import 'gallery_test.dart' show PetsFixture, WalksFixture, pet;

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await (FontLoader(
      'NunitoSans',
    )..addFont(rootBundle.load('assets/fonts/NunitoSans.ttf'))).load();
  });

  for (final ancho in [320.0, 390.0]) {
    for (final escala in [1.0, 1.3, 2.0]) {
      for (final idioma in ['es', 'en', 'pt']) {
        testWidgets('cifras completas $idioma $ancho x$escala', (tester) async {
          tester.view.physicalSize = Size(ancho, 1600);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          await tester.pumpWidget(
            MaterialApp(
              locale: Locale(idioma),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              theme: AppTheme.light,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(escala)),
                child: child!,
              ),
              home: PetDetailScreen(
                mascota: pet,
                repository: PetsFixture(),
                walkRepository: WalksFixture(),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final t = AppLocalizations.of(
            tester.element(find.byType(PetDetailScreen)),
          );
          final textos = [
            find.text(t.cellWeight),
            find.text(t.metricLastWalk),
            find.text(t.metricNextVet),
            find.textContaining(t.measuredWhen('').trim()),
            find.text(t.notScheduled),
          ];
          for (final buscador in textos) {
            final parrafo = tester.renderObject<RenderParagraph>(
              find
                  .descendant(
                    of: buscador.first,
                    matching: find.byType(RichText),
                  )
                  .first,
            );
            final texto = parrafo.text.toPlainText();
            expect(parrafo.didExceedMaxLines, isFalse, reason: texto);
            // Ninguna palabra queda partida entre dos líneas.
            for (final palabra in RegExp(r'\S+').allMatches(texto)) {
              final cajas = parrafo.getBoxesForSelection(
                TextSelection(
                  baseOffset: palabra.start,
                  extentOffset: palabra.end,
                ),
              );
              expect(
                cajas.map((c) => c.top.round()).toSet().length,
                1,
                reason: '"${palabra[0]}" partida en "$texto"',
              );
            }
          }
          expect(tester.takeException(), isNull);
        });
      }
    }
  }
}
