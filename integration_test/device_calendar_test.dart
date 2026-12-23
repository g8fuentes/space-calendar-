// Teste de ponta a ponta no Android (emulador do GitHub Actions):
// a agenda do sistema recebe eventos fictícios (tool/e2e_calendar.sh), o app
// pede a permissão de Agenda, o script toca em Permitir e o teste confere
// que os eventos viraram as missões certas.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:rotina_quest/app/app.dart';
import 'package:rotina_quest/core/time/clock.dart';
import 'package:rotina_quest/core/time/week_utils.dart';
import 'package:rotina_quest/core/weather/weather.dart';
import 'package:rotina_quest/features/game/domain/entities/game_state.dart';
import 'package:rotina_quest/features/game/domain/repositories/game_repository.dart';
import 'package:rotina_quest/features/game/presentation/controllers/game_providers.dart';

class _MemoryRepo implements GameRepository {
  GameState? saved;
  @override
  Future<void> clear() async => saved = null;
  @override
  Future<GameState> load() async => saved ?? GameState.initial(ymd(DateTime.now()));
  @override
  Future<void> save(GameState state) async => saved = state;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('importa a agenda do celular depois de Permitir', (tester) async {
    final repo = _MemoryRepo();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        clockProvider.overrideWithValue(const SystemClock()),
        gameRepositoryProvider.overrideWithValue(repo),
        initialGameStateProvider.overrideWithValue(GameState.initial(ymd(DateTime.now()))),
        weatherSourceProvider.overrideWithValue(() async => const WeatherNow(27, 3)),
      ],
      child: const RotinaQuestApp(),
    ));
    await tester.pump(const Duration(seconds: 1));

    await tester.enterText(find.byType(TextField).first, 'Gui');
    await tester.pump();
    final button = find.text('USAR A GOOGLE AGENDA DO CELULAR');
    expect(button, findsOneWidget);
    await tester.ensureVisible(button);
    await tester.tap(button);

    // Espera a pessoa (o script) tocar em Permitir e a importação terminar.
    final deadline = DateTime.now().add(const Duration(seconds: 90));
    while ((repo.saved?.missions.isEmpty ?? true) && DateTime.now().isBefore(deadline)) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    await tester.pump(const Duration(seconds: 2));

    final missions = repo.saved?.missions ?? [];
    // ignore: avoid_print
    print('E2E_MISSIONS ${jsonEncode([
          for (final m in missions) {'title': m.title, 'days': m.days, 'start': m.start, 'end': m.end}
        ])}');

    final byTitle = {for (final m in missions) m.title: m};
    expect(byTitle.keys.toSet(), {'Academia', 'Reunião'},
        reason: 'Feriado (dia inteiro), Inglês (terminou) e Cancelado ficam de fora');
    expect(byTitle['Academia']!.days, [0, 2, 4]);
    expect((byTitle['Academia']!.start, byTitle['Academia']!.end), ('07:00', '08:00'));
    final tomorrow = DateTime.now().add(const Duration(days: 1));
    expect(byTitle['Reunião']!.days, [tomorrow.weekday - 1]);
    expect((byTitle['Reunião']!.start, byTitle['Reunião']!.end), ('14:00', '15:30'));
    expect(repo.saved!.onboarded, isTrue);
    await tester.pump(const Duration(seconds: 3)); // tempo para a captura de tela
  });
}
