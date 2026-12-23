import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/sound/sfx.dart';
import '../../../../core/time/week_utils.dart';
import '../../domain/services/calendar_import.dart';
import '../../domain/services/game_rules.dart';
import '../widgets/loading_overlay.dart';
import 'game_providers.dart';

/// Lê o arquivo escolhido pela pessoa como texto. null = cancelou.
Future<(String name, String text)?> pickTextFile() async {
  final files = await FilePicker.pickFiles(type: FileType.any);
  if (files.isEmpty) return null;
  final f = files.first;
  final bytes = await f.xFile.readAsBytes();
  return (f.name, utf8.decode(bytes, allowMalformed: true));
}

const _deviceCalendar = MethodChannel('rotina_quest/device_calendar');

/// Importa uma agenda .ics/.cal: escolher o arquivo, tela de carregamento,
/// trocar as missões e avisar o resultado. Com [heroName], conclui a
/// tela inicial. Devolve o erro, se houver.
Future<String?> importCalendar(BuildContext context, WidgetRef ref, {String? heroName}) async {
  final picked = await pickTextFile();
  if (picked == null || !context.mounted) return null;
  final ctrl = ref.read(gameControllerProvider.notifier);
  final result = parseCalendar(picked.$1, picked.$2, ctrl.now);
  final name = picked.$1.length > 22 ? '${picked.$1.substring(0, 22)}…' : picked.$1;
  return _applyImport(context, ref, result, 'LENDO ${name.toUpperCase()}', heroName: heroName);
}

/// Importa as agendas já sincronizadas no celular (a Google Agenda da conta
/// do aparelho): só pede a permissão de agenda do Android, sem arquivo.
Future<String?> importDeviceCalendar(BuildContext context, WidgetRef ref, {String? heroName}) async {
  final List<Object?> rows;
  try {
    rows = await _deviceCalendar.invokeMethod<List<Object?>>('readEvents') ?? const [];
  } on PlatformException catch (e) {
    Sfx.error.play();
    return switch (e.code) {
      'denied' => 'Sem a permissão de agenda não consigo ler seus eventos. Toque de novo e escolha Permitir.',
      'blocked' =>
        'A permissão de agenda está bloqueada. Abra Configurações > Apps > Dev Routine > Permissões > Agenda e escolha Permitir.',
      _ => 'Não consegui ler a agenda do celular (${e.message ?? e.code}).',
    };
  } on MissingPluginException {
    Sfx.error.play();
    return 'Ler a agenda do aparelho só funciona no Android. Use o arquivo .ics.';
  }
  if (!context.mounted) return null;
  final ctrl = ref.read(gameControllerProvider.notifier);
  final maps = [
    for (final r in rows)
      if (r is Map) r
  ];
  if (maps.isEmpty) {
    Sfx.error.play();
    return 'Não achei eventos na agenda do celular. Confira se a conta Google está no aparelho '
        '(Configurações > Contas) com a sincronização da Agenda ligada.';
  }
  final result = parseIcs(deviceEventsToIcs(maps), ctrl.now);
  return _applyImport(context, ref, result, 'LENDO A AGENDA DO CELULAR', heroName: heroName);
}

Future<String?> _applyImport(BuildContext context, WidgetRef ref, ImportResult result, String loading,
    {String? heroName}) async {
  final ctrl = ref.read(gameControllerProvider.notifier);
  final missions = toMissions(result.events);
  await runLoading(context, loading, const Duration(milliseconds: 2400));
  if (result.error != null || missions.isEmpty) {
    Sfx.error.play();
    return result.error ?? 'Nenhum evento com horário foi encontrado nessa agenda.';
  }
  ctrl.apply((s) {
    if (heroName != null) {
      s.name = heroName.trim().isEmpty ? 'Astronauta' : heroName.trim();
      s.onboarded = true;
      s.startDate = ymd(ctrl.now);
    }
    GameRules.importMissions(s, missions);
  });
  Sfx.save.play();
  final slots = missions.fold(0, (a, m) => a + m.days.length);
  final info = result.info;
  final skipped = [
    if (info.skippedAllDay > 0) '${info.skippedAllDay} de dia inteiro',
    if (info.skippedOld > 0) '${info.skippedOld} antigos',
    if (info.skippedOther > 0) '${info.skippedOther} sem horário',
  ];
  ctrl.notify([
    Notice(
      'AGENDA CARREGADA!',
      '${missions.length} eventos viraram $slots missões por semana.'
          '${skipped.isEmpty ? '' : ' Ignorei ${skipped.join(', ')}.'}'
          ' Marque cada missão concluída para levar o personagem mais longe.',
      sound: 'none',
    ),
  ]);
  return null;
}
