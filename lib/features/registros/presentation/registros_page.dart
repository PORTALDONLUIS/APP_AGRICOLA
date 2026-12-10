import 'dart:convert';

import 'package:donluis_forms/features/registros/presentation/registros_sync_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/form_registry.dart';
import '../../../app/providers.dart';
import '../../../app/cartilla_report_registry.dart';
import '../../cartillas/domain/cartilla_config_registry.dart';
import '../../cartillas/domain/cartilla_form_models.dart';
import '../../cartillas/domain/report/cartilla_report_provider.dart';
import '../../cartillas/presentation/report/cartilla_report_page.dart';
import '../../../app/theme/donluis_theme.dart';
import 'cartilla_map_page.dart';
import '../../../core/sync/sync_models.dart';
import '../../master/presentation/master_providers.dart';
import '../../../shared/widgets/donluis_empty_state.dart';
import '../../../shared/widgets/donluis_gradient_scaffold.dart';
import '../../../shared/widgets/donluis_app_bar.dart';
import '../../../shared/widgets/app_loading_overlay.dart';
import '../data/registros_local_ds.dart';
import '../domain/registro.dart';
import 'registros_controller.dart';

/// Rango del día actual en UTC para zona UTC-5 (inicio y fin en UTC).
({DateTime start, DateTime end}) _todayRangeUtc5() {
  final nowUtc = DateTime.now().toUtc();
  final utcMinus5 = nowUtc.subtract(const Duration(hours: 5));
  final start = DateTime.utc(
    utcMinus5.year,
    utcMinus5.month,
    utcMinus5.day,
    5,
    0,
  );
  final end = start.add(const Duration(hours: 24));
  return (start: start, end: end);
}

List<Registro> _filterRegistrosOfTodayUtc5(List<Registro> items) {
  final range = _todayRangeUtc5();
  return items.where((r) {
    final t = r.registrationDateTimeUtc();
    return !t.isBefore(range.start) && t.isBefore(range.end);
  }).toList();
}

/// Quita prefijo tipo "Plantilla" / "Plantilla:" del nombre mostrado en servidor.
String _displayPlantillaName(String raw) {
  var s = raw.trim();
  if (s.isEmpty) return raw;
  final lower = s.toLowerCase();
  if (lower.startsWith('plantilla')) {
    s = s.substring('plantilla'.length).trim();
    if (s.startsWith(':') ||
        s.startsWith('-') ||
        s.startsWith('–') ||
        s.startsWith('—')) {
      s = s.substring(1).trim();
    }
  }
  return s.isEmpty ? raw.trim() : s;
}

DateTime _displayRegistroDateTime(DateTime value) {
  return value.isUtc ? value.toLocal() : value;
}

String _formatClock(DateTime value) {
  final local = _displayRegistroDateTime(value);
  final h = local.hour.toString().padLeft(2, '0');
  final m = local.minute.toString().padLeft(2, '0');
  return '$h:$m';
}

String _formatRegistroCreatedTime(Registro r) => _formatClock(r.createdAt);

String _formatRegistroUpdatedTime(Registro r) => _formatClock(r.updatedAt);

bool _isPodaTemplate(String templateKey) {
  final normalized = templateKey.trim().toLowerCase().replaceAll('-', '_');
  return normalized == 'cartilla_poda' || normalized == 'cartilla_podas';
}

List<Registro> _filterRegistrosByDatesUtc5(
  List<Registro> items, {
  required DateTime startDate,
  required DateTime endDate,
}) {
  final start = DateUtils.dateOnly(startDate);
  final end = DateUtils.dateOnly(endDate);
  return items.where((registro) {
    final utcMinus5 = registro.registrationDateTimeUtc().subtract(
      const Duration(hours: 5),
    );
    final operationalDate = DateTime(
      utcMinus5.year,
      utcMinus5.month,
      utcMinus5.day,
    );
    return !operationalDate.isBefore(start) && !operationalDate.isAfter(end);
  }).toList();
}

bool _usesAllPendingDays(String templateKey) => const {'cartilla_brix_moscatel','cartilla_cosecha_uva'}.contains(templateKey.trim().toLowerCase().replaceAll('-', '_'));

bool _isBrixMoscatelTemplate(String templateKey) {
  final normalized = templateKey.trim().toLowerCase().replaceAll('-', '_');
  return normalized == 'cartilla_brix_moscatel';
}

/// Línea principal de contexto para el registro.
(String loteLine, String? detailLine) _registroContextLines(
  Registro r,
  Map<int, String> loteDescriptions,
) {
  final lid = _registroLoteId(r);

  String loteLine;
  if (lid != null) {
    final desc = loteDescriptions[lid];
    if (desc != null && desc.trim().isNotEmpty) {
      loteLine = desc.trim();
    } else {
      loteLine = 'Lote $lid';
    }
  } else {
    loteLine = 'Sin lote';
  }

  return (loteLine, null);
}

int? _registroLoteId(Registro r) {
  int? lid = r.loteId;
  if (lid != null) return lid;

  final payload = r.normalizedPayload();
  final header = payload['header'] as Map<String, dynamic>? ?? {};
  final h = header['loteId'];
  if (h is int) return h;
  if (h is num) return h.toInt();
  if (h is String) return int.tryParse(h.trim());
  return null;
}

List<_RegistroLoteGroup> _buildRegistroLoteGroups(
  List<Registro> registros,
  Map<int, String> loteDescriptions,
) {
  final groups = <String, _MutableRegistroLoteGroup>{};
  final orderedKeys = <String>[];

  for (final registro in registros) {
    final loteId = _registroLoteId(registro);
    final key = loteId?.toString() ?? 'sin_lote';
    final group = groups.putIfAbsent(key, () {
      orderedKeys.add(key);
      final (loteLine, _) = _registroContextLines(registro, loteDescriptions);
      return _MutableRegistroLoteGroup(loteId: loteId, loteLine: loteLine);
    });
    group.registros.add(registro);
  }

  return [for (final key in orderedKeys) groups[key]!.toImmutable()];
}

class _MutableRegistroLoteGroup {
  final int? loteId;
  final String loteLine;
  final List<Registro> registros = [];

  _MutableRegistroLoteGroup({required this.loteId, required this.loteLine});

  _RegistroLoteGroup toImmutable() {
    final orderedForRef = [...registros]
      ..sort((a, b) => a.localId.compareTo(b.localId));
    final refsByLocalId = <int, int>{
      for (var i = 0; i < orderedForRef.length; i++)
        orderedForRef[i].localId: i + 1,
    };

    return _RegistroLoteGroup(
      loteId: loteId,
      loteLine: loteLine,
      registros: List.unmodifiable(registros),
      refsByLocalId: refsByLocalId,
    );
  }
}

class _RegistroLoteGroup {
  final int? loteId;
  final String loteLine;
  final List<Registro> registros;
  final Map<int, int> refsByLocalId;

  const _RegistroLoteGroup({
    required this.loteId,
    required this.loteLine,
    required this.registros,
    required this.refsByLocalId,
  });

  int visualRefFor(Registro registro) => refsByLocalId[registro.localId] ?? 1;
}

bool _isRegistroSynced(Registro r) =>
    r.serverId != null || r.syncStatus == SyncStatus.synced;

bool _isFitoTableTemplate(String templateKey) {
  final normalized = templateKey.trim().toLowerCase().replaceAll('-', '_');
  return normalized == 'cartilla_fito' ||
      normalized == 'cartilla_fitosanidad';
}

bool _hasTableValue(dynamic value) {
  if (value == null) return false;
  if (value is String) return value.trim().isNotEmpty;
  if (value is Iterable) return value.isNotEmpty;
  if (value is Map) return value.isNotEmpty;
  return true;
}

String _compactTableLabel(String label) {
  final compact = label.replaceFirst(RegExp(r'^\s*\d+\.\s*'), '').trim();
  return compact.isEmpty ? label.trim() : compact;
}

dynamic _payloadValueForColumn(
  Map<String, dynamic> payload,
  _RegistroFieldColumn column,
) {
  final header = payload['header'] as Map<String, dynamic>? ?? {};
  final body = payload['body'] as Map<String, dynamic>? ?? {};

  if (column.type == CartillaFieldType.signaturePad) {
    return null;
  }

  if (column.type == CartillaFieldType.photo) {
    final rawFotos = body['fotos'];
    if (rawFotos is! List) return null;
    final slot = column.photoIndex ?? 0;
    for (final foto in rawFotos) {
      if (foto is! Map) continue;
      final rawSlot = foto['slot'];
      final fotoSlot = rawSlot is num
          ? rawSlot.toInt()
          : int.tryParse(rawSlot?.toString() ?? '');
      if (fotoSlot == slot) return foto;
    }
    return null;
  }

  final primary = column.isHeader ? header[column.key] : body[column.key];
  if (_hasTableValue(primary)) return primary;

  // Registros antiguos pueden tener algunos campos de formulario en header
  // aunque hoy la configuración los declare en body, o viceversa.
  final fallback = column.isHeader ? body[column.key] : header[column.key];
  return fallback;
}

String _formatTableValue(dynamic value) {
  if (value == null) return '—';
  if (value is String) return value.trim().isEmpty ? '—' : value.trim();
  if (value is num) {
    return value == value.toInt() ? value.toInt().toString() : value.toString();
  }
  if (value is bool) return value ? 'Sí' : 'No';
  if (value is Iterable) {
    final count = value.length;
    return count == 0 ? '—' : '$count item(s)';
  }
  if (value is Map) {
    final localPath = value['localPath']?.toString();
    final serverUrl = value['serverUrl']?.toString();
    if ((localPath != null && localPath.isNotEmpty) ||
        (serverUrl != null && serverUrl.isNotEmpty)) {
      return 'Foto';
    }
    return value.isEmpty ? '—' : 'Dato';
  }
  return value.toString();
}

String _formatSyncLabel(Registro registro) {
  if (registro.serverId != null) return 'Sincronizado';
  switch (registro.syncStatus) {
    case SyncStatus.local:
      return 'Local';
    case SyncStatus.pending:
      return 'Pendiente';
    case SyncStatus.synced:
      return 'Sincronizado';
    case SyncStatus.failed:
      return 'Error';
  }
}

Future<void> _openRegistroForEdit(
  BuildContext context, {
  required String templateKey,
  required Registro registro,
  required Future<void> Function(String route, Map<String, dynamic> arguments)
  openForm,
}) async {
  final formRoute = FormRegistry.routeFor(templateKey);
  if (!_isPodaTemplate(templateKey)) {
    await openForm(formRoute, {'localId': registro.localId});
    return;
  }

  final mode = await _showPodaOpenModeSheet(
    context,
    hasFinalData: _podaHasFinalData(registro),
  );
  if (mode == null || !context.mounted) return;

  await openForm(formRoute, {
    'localId': registro.localId,
    if (mode == _PodaCreateMode.editFinal) 'podaFinalMode': true,
  });
}

List<_RegistroFieldColumn> _buildRegistroFieldColumns(
  String templateKey,
  Iterable<Registro> registros,
) {
  final config = CartillaConfigRegistry.resolve(templateKey);
  final fields = <_RegistroFieldColumn>[];
  final seen = <String>{};

  for (final section in config.sections) {
    for (final field in section.fields) {
      if (!seen.add(field.key)) continue;
      fields.add(
        _RegistroFieldColumn(
          key: field.key,
          label: _compactTableLabel(field.label),
          sectionLabel: section.title,
          isHeader: config.headerKeys.contains(field.key),
          type: field.type,
          photoIndex: field.photoIndex,
        ),
      );
    }
  }

  if (_isPodaTemplate(templateKey)) {
    final finalKeys = <String>{};
    var hasFinalFotos = false;
    for (final registro in registros) {
      final payload = registro.normalizedPayload();
      final body = payload['body'] as Map<String, dynamic>? ?? {};
      for (final entry in body.entries) {
        if (entry.key.startsWith('final_') && _hasTableValue(entry.value)) {
          finalKeys.add(entry.key);
        }
      }
      hasFinalFotos = hasFinalFotos || _hasTableValue(body['finalFotos']);
    }
    final existing = fields.toList(growable: false);
    for (final field in existing) {
      if (field.type == CartillaFieldType.photo ||
          field.type == CartillaFieldType.signaturePad) {
        continue;
      }
      final finalKey = 'final_${field.key}';
      if (!finalKeys.contains(finalKey) || !seen.add(finalKey)) continue;
      fields.add(
        _RegistroFieldColumn(
          key: finalKey,
          label: 'Final ${field.label}',
          sectionLabel: field.sectionLabel,
          isHeader: false,
          type: field.type,
        ),
      );
    }

    if (hasFinalFotos && seen.add('finalFotos')) {
      fields.add(
        const _RegistroFieldColumn(
          key: 'finalFotos',
          label: 'Fotos finales',
          sectionLabel: 'FINAL',
          isHeader: false,
        ),
      );
    }
  }

  return fields;
}

enum _PodaCreateMode { editCurrent, editFinal }

enum _RegistrosViewMode { list, table }

class _RegistroFieldColumn {
  final String key;
  final String label;
  final String? sectionLabel;
  final bool isHeader;
  final CartillaFieldType? type;
  final int? photoIndex;

  const _RegistroFieldColumn({
    required this.key,
    required this.label,
    this.sectionLabel,
    required this.isHeader,
    this.type,
    this.photoIndex,
  });
}

bool _podaHasFinalData(Registro registro) {
  final payload = registro.normalizedPayload();
  final body = payload['body'] as Map<String, dynamic>? ?? {};

  for (final entry in body.entries) {
    if (!entry.key.startsWith('final_')) continue;
    final value = entry.value;
    if (value == null) continue;
    if (value is String && value.trim().isEmpty) continue;
    if (value is Iterable && value.isEmpty) continue;
    if (value is Map && value.isEmpty) continue;
    return true;
  }

  final finalFotos = body['finalFotos'];
  if (finalFotos is Iterable && finalFotos.isNotEmpty) return true;

  return false;
}

typedef _TemplateSyncPreview = ({
  int totalRegistros,
  int nuevosPendientes,
  int conFotosPendientes,
});

List<Map<String, dynamic>> _pendingFotosFromRegistroData(
  Map<String, dynamic> dataMap,
) {
  final body = dataMap['body'];
  List<dynamic> raw = const [];
  if (body is Map && body['fotos'] is List) {
    raw = body['fotos'] as List;
  } else if (dataMap['fotos'] is List) {
    raw = dataMap['fotos'] as List;
  }

  return raw
      .whereType<Map>()
      .map((e) => Map<String, dynamic>.from(e.cast<String, dynamic>()))
      .where((f) {
        final localPath = f['localPath'] as String?;
        final serverUrl = f['serverUrl'] as String?;
        return localPath != null &&
            localPath.isNotEmpty &&
            (serverUrl == null || serverUrl.isEmpty);
      })
      .toList();
}

Future<_TemplateSyncPreview> _buildTemplateSyncPreview(
  WidgetRef ref, {
  required int plantillaId,
  required Set<int> visibleLocalIds,
  required String templateKey,
}) async {
  final local = ref.read(registrosLocalDSProvider);
  final userId = ref.read(currentUserIdProvider);

  if (_isBrixMoscatelTemplate(templateKey)) {
    final count = await local.countSyncQueue(
      userId: userId,
      templateKey: templateKey,
      plantillaId: plantillaId,
    );
    return (
      totalRegistros: count,
      nuevosPendientes: count,
      conFotosPendientes: 0,
    );
  }

  final pendientes = (await local.listSyncQueue(
    plantillaId: plantillaId,
    userId: userId,
  )).where((registro) => _usesAllPendingDays(templateKey) || visibleLocalIds.contains(registro.localId)).toList();
  final syncedWithServer = await local.listWithServerId(
    plantillaId: plantillaId,
    userId: userId,
  );

  var conFotosPendientes = 0;
  for (final registro in syncedWithServer) {
    if (!_usesAllPendingDays(templateKey) && !visibleLocalIds.contains(registro.localId)) continue;
    if (_usesAllPendingDays(templateKey) && registro.syncStatus.name != 'synced') continue;
    final dataMap = (jsonDecode(registro.dataJson) as Map)
        .cast<String, dynamic>();
    if (_pendingFotosFromRegistroData(dataMap).isNotEmpty) {
      conFotosPendientes++;
    }
  }

  return (
    totalRegistros: pendientes.length + conFotosPendientes,
    nuevosPendientes: pendientes.length,
    conFotosPendientes: conFotosPendientes,
  );
}

Future<bool> _confirmTemplateSyncUpload(
  BuildContext context, {
  required String plantillaTitulo,
  required _TemplateSyncPreview preview,
  bool includeEarlierDays = false,
}) async {
  final total = preview.totalRegistros;
  if (total <= 0) return false;

  final detailParts = <String>[
    if (preview.nuevosPendientes > 0)
      '${preview.nuevosPendientes} registro(s) pendientes',
    if (preview.conFotosPendientes > 0)
      '${preview.conFotosPendientes} registro(s) con fotos pendientes',
  ];

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Confirmar subida'),
      content: Text(
        'Se subirán $total registro(s) de "$plantillaTitulo" a la nube.\n\n'
        '${includeEarlierDays ? 'Se incluirán tus muestras pendientes de días anteriores.' : 'Solo se enviarán los registros que se muestran en esta pantalla.'}\n\n'
        '${detailParts.join(' y ')}.\n\n'
        '¿Deseas continuar?',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancelar'),
        ),
        FilledButton.icon(
          onPressed: () => Navigator.pop(ctx, true),
          icon: const Icon(Icons.cloud_upload_outlined),
          label: const Text('Continuar'),
        ),
      ],
    ),
  );

  return confirmed == true;
}

enum _CloudDownloadRange {
  lastDay,
  last7Days,
  last15Days,
  last30Days,
  all,
  custom,
}

class _CloudDownloadSelection {
  final _CloudDownloadRange range;
  final DateTime? startDate;
  final DateTime? endDate;

  const _CloudDownloadSelection({
    required this.range,
    required this.startDate,
    required this.endDate,
  });
}

String _cloudDownloadRangeLabel(_CloudDownloadRange range) {
  switch (range) {
    case _CloudDownloadRange.lastDay:
      return 'Último día';
    case _CloudDownloadRange.last7Days:
      return 'Últimos 7 días';
    case _CloudDownloadRange.last15Days:
      return 'Últimos 15 días';
    case _CloudDownloadRange.last30Days:
      return 'Últimos 30 días';
    case _CloudDownloadRange.all:
      return 'Todos los días';
    case _CloudDownloadRange.custom:
      return 'Personalizado';
  }
}

_CloudDownloadSelection _selectionForCloudRange(
  _CloudDownloadRange range,
  DateTime? customStart,
  DateTime? customEnd,
) {
  final today = DateUtils.dateOnly(DateTime.now());
  int? days;
  switch (range) {
    case _CloudDownloadRange.lastDay:
      days = 1;
    case _CloudDownloadRange.last7Days:
      days = 7;
    case _CloudDownloadRange.last15Days:
      days = 15;
    case _CloudDownloadRange.last30Days:
      days = 30;
    case _CloudDownloadRange.all:
      days = null;
    case _CloudDownloadRange.custom:
      return _CloudDownloadSelection(
        range: range,
        startDate: customStart,
        endDate: customEnd,
      );
  }
  if (days == null) {
    return _CloudDownloadSelection(
      range: range,
      startDate: null,
      endDate: null,
    );
  }
  return _CloudDownloadSelection(
    range: range,
    startDate: today.subtract(Duration(days: days - 1)),
    endDate: today,
  );
}

Future<_CloudDownloadSelection?> _showBrixMoscatelDownloadDialog(
  BuildContext context,
) {
  var selectedRange = _CloudDownloadRange.lastDay;
  DateTime? customStart;
  DateTime? customEnd;

  return showDialog<_CloudDownloadSelection>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) => AlertDialog(
        title: const Text('Sincronización de muestras'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Descargará las muestras de esta cartilla que están en la nube y actualizará las muestras que hayan sido modificadas. También eliminará del teléfono las muestras que hayan sido borradas en la nube.',
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                const Text('Muestras de:'),
                const SizedBox(width: 14),
                Expanded(
                  child: DropdownButtonFormField<_CloudDownloadRange>(
                    value: selectedRange,
                    isExpanded: true,
                    decoration: const InputDecoration(isDense: true),
                    items: _CloudDownloadRange.values
                        .map(
                          (range) => DropdownMenuItem(
                            value: range,
                            child: Text(_cloudDownloadRangeLabel(range)),
                          ),
                        )
                        .toList(growable: false),
                    onChanged: (range) async {
                      if (range == null) return;
                      if (range == _CloudDownloadRange.custom) {
                        final picked = await showDateRangePicker(
                          context: ctx,
                          firstDate: DateTime(2020),
                          lastDate: DateTime.now(),
                          initialDateRange:
                              customStart != null && customEnd != null
                              ? DateTimeRange(
                                  start: customStart!,
                                  end: customEnd!,
                                )
                              : null,
                        );
                        if (picked == null) return;
                        customStart = DateUtils.dateOnly(picked.start);
                        customEnd = DateUtils.dateOnly(picked.end);
                      }
                      setDialogState(() => selectedRange = range);
                    },
                  ),
                ),
              ],
            ),
            if (selectedRange == _CloudDownloadRange.custom &&
                customStart != null &&
                customEnd != null) ...[
              const SizedBox(height: 8),
              Text(
                'Desde ${customStart!.day.toString().padLeft(2, '0')}/${customStart!.month.toString().padLeft(2, '0')}/${customStart!.year} '
                'hasta ${customEnd!.day.toString().padLeft(2, '0')}/${customEnd!.month.toString().padLeft(2, '0')}/${customEnd!.year}',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed:
                selectedRange == _CloudDownloadRange.custom &&
                    (customStart == null || customEnd == null)
                ? null
                : () => Navigator.pop(
                    ctx,
                    _selectionForCloudRange(
                      selectedRange,
                      customStart,
                      customEnd,
                    ),
                  ),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFF2E9D45),
            ),
            child: const Text('Sincronizar solo mis muestras'),
          ),
        ],
      ),
    ),
  );
}

Future<_PodaCreateMode?> _showPodaOpenModeSheet(
  BuildContext context, {
  required bool hasFinalData,
}) {
  return showModalBottomSheet<_PodaCreateMode>(
    context: context,
    showDragHandle: true,
    builder: (ctx) {
      final colorScheme = Theme.of(ctx).colorScheme;
      final titleStyle = TextStyle(
        color: colorScheme.onSurface,
        fontSize: 17,
        fontWeight: FontWeight.w700,
      );
      final subtitleStyle = TextStyle(
        color: colorScheme.onSurfaceVariant,
        fontSize: 14,
        height: 1.3,
      );

      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: colorScheme.outline.withValues(alpha: 0.75),
                  ),
                ),
                child: ListTile(
                  leading: Icon(
                    Icons.edit_outlined,
                    color: colorScheme.primary,
                  ),
                  title: Text('Editar actual', style: titleStyle),
                  subtitle: Text(
                    'Edita el registro inicial como lo haces normalmente.',
                    style: subtitleStyle,
                  ),
                  onTap: () =>
                      Navigator.of(ctx).pop(_PodaCreateMode.editCurrent),
                ),
              ),
              const SizedBox(height: 10),
              Container(
                decoration: BoxDecoration(
                  color: colorScheme.primary.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: colorScheme.primary.withValues(alpha: 0.28),
                  ),
                ),
                child: ListTile(
                  leading: Icon(
                    Icons.compare_arrows,
                    color: colorScheme.primary,
                  ),
                  title: Text(
                    hasFinalData
                        ? 'Editar registro final'
                        : 'Ingresar registro final',
                    style: titleStyle,
                  ),
                  subtitle: Text(
                    'Bloquea las secciones no comparativas y captura los datos corregidos.',
                    style: subtitleStyle,
                  ),
                  onTap: () => Navigator.of(ctx).pop(_PodaCreateMode.editFinal),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

Future<void> _confirmAndDelete(
  BuildContext context,
  WidgetRef ref,
  Registro registro,
  RegistrosLocalDS local,
  int visualRef,
) async {
  final remote = ref.read(registrosRemoteDSProvider);
  final synced = _isRegistroSynced(registro);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Eliminar registro'),
      content: Text(
        synced
            ? '¿Eliminar el registro sincronizado?\n\n'
                  'Código: ${registro.displayClientCode}\n'
                  'Servidor: #${registro.serverId ?? '-'}\n'
                  'Ref. #$visualRef\n\n'
                  'Se borrará del dispositivo y también del backend.'
            : '¿Eliminar el registro local?\n\n'
                  'Código: ${registro.displayClientCode}\n'
                  'Ref. #$visualRef\n'
                  'Ref. local: #${registro.localId}\n\n'
                  'Esta acción no se puede deshacer.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancelar'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: TextButton.styleFrom(foregroundColor: Colors.red),
          child: const Text('Eliminar'),
        ),
      ],
    ),
  );
  if (confirmed != true) return;

  try {
    if (synced) {
      await remote.deleteRegistroByClientRecordId(registro.clientRecordId);
    }
    await local.deleteByLocalId(registro.localId);

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            synced
                ? 'Registro eliminado en app y backend'
                : 'Registro eliminado localmente',
          ),
        ),
      );
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo eliminar el registro: $e')),
      );
    }
  }
}

class RegistrosPage extends ConsumerStatefulWidget {
  final int plantillaId;
  final String templateKey;
  final String plantillaNombre;

  const RegistrosPage({
    super.key,
    required this.plantillaId,
    required this.templateKey,
    required this.plantillaNombre,
  });

  @override
  ConsumerState<RegistrosPage> createState() => _RegistrosPageState();
}

class _RegistrosPageState extends ConsumerState<RegistrosPage> {
  _RegistrosViewMode _viewMode = _RegistrosViewMode.list;
  bool _showDownloadedRange = false;
  DateTime? _downloadedStartDate;
  DateTime? _downloadedEndDate;
  bool _coveringRouteOpen = false;
  int _tablePageIndex = 0;
  int _tableRowsPerPage = 25;

  Future<void> _openAbove(Future<void> Function() open) async {
    if (_coveringRouteOpen) return;
    setState(() => _coveringRouteOpen = true);
    try {
      await open();
    } finally {
      if (mounted) setState(() => _coveringRouteOpen = false);
    }
  }

  Future<void> _openRegistro(Registro registro) => _openRegistroForEdit(
    context,
    templateKey: widget.templateKey,
    registro: registro,
    openForm: (route, arguments) => _openAbove(
      () async => Navigator.pushNamed(context, route, arguments: arguments),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final plantillaId = widget.plantillaId;
    final templateKey = widget.templateKey;
    final plantillaNombre = widget.plantillaNombre;
    // La lista no debe releer ni reconstruir toda la cartilla por cada +1
    // mientras su formulario está encima. Al volver se abre un stream fresco.
    final registrosAsync = _coveringRouteOpen
        ? const AsyncLoading<List<Registro>>()
        : ref.watch(registrosByPlantillaProvider(plantillaId));
    final lotesAsync = ref.watch(lotesStreamProvider);
    final syncState = ref.watch(registrosSyncControllerProvider);

    final plantillaTitulo = _displayPlantillaName(plantillaNombre);
    final loteDescriptions = lotesAsync.maybeWhen(
      data: (lotes) => {for (final l in lotes) l.idLote: l.descripcion},
      orElse: () => <int, String>{},
    );
    final visibleLocalIdsForUpload = registrosAsync.maybeWhen(
      data: (items) {
        final visibleItems = !_showDownloadedRange
            ? _filterRegistrosOfTodayUtc5(items)
            : _downloadedStartDate == null
            ? items
            : _filterRegistrosByDatesUtc5(
                items,
                startDate: _downloadedStartDate!,
                endDate: _downloadedEndDate!,
              );
        return visibleItems.map((registro) => registro.localId).toSet();
      },
      orElse: () => <int>{},
    );

    return AppLoadingOverlay(
      loading: syncState.isSyncing,
      message: 'Sincronizando registros...',
      child: DonLuisGradientScaffold(
        appBar: DonLuisAppBar(
          title: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                plantillaTitulo,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
              ),
              Text(
                !_showDownloadedRange
                    ? 'Registros del día'
                    : 'Registros descargados',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w400,
                  color: Colors.white.withValues(alpha: 0.88),
                ),
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'Mapa',
              icon: const Icon(Icons.map),
              onPressed: () => _openAbove(
                () async => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => CartillaMapPage(
                      plantillaId: plantillaId,
                      templateKey: templateKey,
                      plantillaNombre: plantillaNombre,
                    ),
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Reporte diario',
              icon: const Icon(Icons.bar_chart),
              onPressed: () {
                final now = DateTime.now();
                final day = DateTime(now.year, now.month, now.day);
                final userId = ref.read(currentUserIdProvider);
                final reportConfigs = CartillaReportRegistry.tryResolveAll(
                  templateKey,
                );
                if (reportConfigs.isEmpty) {
                  ref.invalidate(
                    cartillaReportProvider(
                      CartillaReportRequest(
                        templateKey: templateKey,
                        date: day,
                        userId: userId,
                      ),
                    ),
                  );
                } else {
                  for (final config in reportConfigs) {
                    ref.invalidate(
                      cartillaReportProvider(
                        CartillaReportRequest(
                          templateKey: templateKey,
                          reportKey: config.reportKey,
                          date: day,
                          userId: userId,
                        ),
                      ),
                    );
                  }
                }
                _openAbove(
                  () async => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => CartillaReportPage(
                        templateKey: templateKey,
                        day: day,
                        plantillaNombre: plantillaNombre,
                        plantillaId: plantillaId,
                      ),
                    ),
                  ),
                );
              },
            ),
            Consumer(
              builder: (context, ref, _) {
                final sync = ref.watch(registrosSyncControllerProvider);
                final isBusy = sync.isSyncing;

                return IconButton(
                  tooltip: isBusy
                      ? 'Sincronizando ${sync.current}/${sync.total}'
                      : 'Subir registros a la nube',
                  onPressed: isBusy
                      ? null
                      : () async {
                          final preview = await _buildTemplateSyncPreview(
                            ref,
                            plantillaId: plantillaId,
                            visibleLocalIds: visibleLocalIdsForUpload,
                            templateKey: templateKey,
                          );
                          if (preview.totalRegistros == 0) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'No hay registros pendientes por subir.',
                                  ),
                                ),
                              );
                            }
                            return;
                          }
                          if (!context.mounted) return;

                          final confirmed = await _confirmTemplateSyncUpload(
                            context,
                            plantillaTitulo: plantillaTitulo,
                            preview: preview,
                            includeEarlierDays: _usesAllPendingDays(
                              templateKey,
                            ),
                          );
                          if (!confirmed) return;

                          await ref
                              .read(registrosSyncControllerProvider.notifier)
                              .sync(
                                templateKey: templateKey,
                                plantillaId: plantillaId,
                                localIds: _usesAllPendingDays(templateKey)
                                    ? null
                                    : visibleLocalIdsForUpload,
                              );

                          final st = ref.read(registrosSyncControllerProvider);
                          if (context.mounted) {
                            if (st.remainingSamples > 0) {
                              await showDialog<void>(
                                context: context,
                                builder: (ctx) => AlertDialog(
                                  icon: const Icon(
                                    Icons.cloud_off_rounded,
                                    color: Colors.orange,
                                  ),
                                  title: const Text('Subida incompleta'),
                                  content: Text(
                                    '${st.remainingSamples} muestra(s) no se llegaron a subir.\n\n'
                                    'Verifica tu conexión e intenta nuevamente.',
                                  ),
                                  actions: [
                                    FilledButton(
                                      onPressed: () => Navigator.pop(ctx),
                                      child: const Text('Entendido'),
                                    ),
                                  ],
                                ),
                              );
                              return;
                            }
                            final msg =
                                st.message ??
                                'Sync terminado: ${st.ok} OK, ${st.fail} con error';
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(msg),
                                duration: const Duration(seconds: 3),
                              ),
                            );
                          }
                        },
                  icon: isBusy
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('${sync.current}/${sync.total}'),
                            const SizedBox(width: 8),
                            const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          ],
                        )
                      : const Icon(Icons.cloud_upload_outlined),
                );
              },
            ),
          ],
        ),
        body: _coveringRouteOpen
            ? const SizedBox.shrink()
            : registrosAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => Center(child: Text('Error: $e')),
                data: (items) {
                  final visibleItems = !_showDownloadedRange
                      ? _filterRegistrosOfTodayUtc5(items)
                      : _downloadedStartDate == null
                      ? items
                      : _filterRegistrosByDatesUtc5(
                          items,
                          startDate: _downloadedStartDate!,
                          endDate: _downloadedEndDate!,
                        );
                  if (visibleItems.isEmpty) {
                    return DonLuisEmptyState(
                      message: !_showDownloadedRange
                          ? 'No hay registros del día'
                          : 'No hay registros en el rango descargado',
                      submessage: !_showDownloadedRange
                          ? '$plantillaTitulo · Solo se listan los de hoy (UTC-5). Toca + para crear uno.'
                          : '$plantillaTitulo · Prueba otro rango de descarga.',
                      icon: Icons.today_outlined,
                    );
                  }

                  final local = ref.read(registrosLocalDSProvider);
                  final loteGroups = _buildRegistroLoteGroups(
                    visibleItems,
                    loteDescriptions,
                  );

                  return Column(
                    children: [
                      _RegistrosViewModeSelector(
                        value: _viewMode,
                        onChanged: (mode) => setState(() => _viewMode = mode),
                        registrosCount: visibleItems.length,
                        registrosLabel: !_showDownloadedRange
                            ? 'Muestras hoy'
                            : 'Muestras descargadas',
                      ),
                      Expanded(
                        child: _viewMode == _RegistrosViewMode.table
                            ? _RegistrosLiteralTableView(
                                templateKey: templateKey,
                                groups: loteGroups,
                                loteDescriptions: loteDescriptions,
                                pageIndex: _tablePageIndex,
                                rowsPerPage: _tableRowsPerPage,
                                onPageChanged: (page) =>
                                    setState(() => _tablePageIndex = page),
                                onRowsPerPageChanged: (size) => setState(() {
                                  _tableRowsPerPage = size;
                                  _tablePageIndex = 0;
                                }),
                                onOpen: _openRegistro,
                                onDelete: (registro, visualRef) =>
                                    _confirmAndDelete(
                                      context,
                                      ref,
                                      registro,
                                      local,
                                      visualRef,
                                    ),
                              )
                            : _RegistrosLazyList(
                                groups: loteGroups,
                                loteDescriptions: loteDescriptions,
                                onOpen: _openRegistro,
                                onDelete: (registro, visualRef) =>
                                    _confirmAndDelete(
                                      context,
                                      ref,
                                      registro,
                                      local,
                                      visualRef,
                                    ),
                              ),
                      ),
                    ],
                  );
                },
              ),
        floatingActionButton: _buildFloatingActions(
          context: context,
          plantillaId: plantillaId,
          templateKey: templateKey,
          syncState: syncState,
        ),
      ),
    );
  }

  Widget _buildFloatingActions({
    required BuildContext context,
    required int plantillaId,
    required String templateKey,
    required RegistrosSyncState syncState,
  }) {
    Future<void> createRecord() async {
      await _openAbove(() async {
        final nav = Navigator.of(context);
        final local = ref.read(registrosLocalDSProvider);
        final userId = ref.read(currentUserIdProvider);
        final localId = await local.createDraft(
          plantillaId: plantillaId,
          templateKey: templateKey,
          userId: userId,
        );
        if (!mounted) return;
        final formRoute = FormRegistry.routeFor(templateKey);
        await nav.pushNamed(formRoute, arguments: {'localId': localId});
      });
    }

    final createButton = FloatingActionButton(
      heroTag: 'new-$plantillaId',
      tooltip: 'Nuevo registro',
      onPressed: createRecord,
      child: const Icon(Icons.add),
    );
    if (!_isBrixMoscatelTemplate(templateKey)) return createButton;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        FloatingActionButton.small(
          heroTag: 'download-brix-moscatel-$plantillaId',
          tooltip: 'Descargar mis muestras desde la nube',
          backgroundColor: const Color(0xFF2E9D45),
          foregroundColor: Colors.white,
          onPressed: syncState.isSyncing
              ? null
              : () async {
                  final selection = await _showBrixMoscatelDownloadDialog(
                    context,
                  );
                  if (selection == null || !context.mounted) return;
                  await ref
                      .read(registrosSyncControllerProvider.notifier)
                      .downloadBrixMoscatel(
                        startDate: selection.startDate,
                        endDate: selection.endDate,
                      );
                  if (!context.mounted) return;
                  final state = ref.read(registrosSyncControllerProvider);
                  if (state.lastError == null) {
                    setState(() {
                      _showDownloadedRange = true;
                      _downloadedStartDate = selection.startDate;
                      _downloadedEndDate = selection.endDate;
                    });
                  }
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(state.lastError ?? state.message ?? ''),
                      backgroundColor: state.lastError == null
                          ? const Color(0xFF2E9D45)
                          : null,
                    ),
                  );
                },
          child: const Icon(Icons.cloud_download_outlined),
        ),
        const SizedBox(height: 12),
        createButton,
      ],
    );
  }
}

class _RegistrosViewModeSelector extends StatelessWidget {
  final _RegistrosViewMode value;
  final ValueChanged<_RegistrosViewMode> onChanged;
  final int registrosCount;
  final String registrosLabel;

  const _RegistrosViewModeSelector({
    required this.value,
    required this.onChanged,
    required this.registrosCount,
    required this.registrosLabel,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 8,
        children: [
          Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: DonLuisColors.primary.withValues(alpha: 0.14),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.06),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _ViewModeButton(
                  icon: Icons.view_list_outlined,
                  label: 'Lista',
                  selected: value == _RegistrosViewMode.list,
                  onTap: () => onChanged(_RegistrosViewMode.list),
                ),
                Container(
                  width: 1,
                  height: 36,
                  color: DonLuisColors.primary.withValues(alpha: 0.1),
                ),
                _ViewModeButton(
                  icon: Icons.table_chart_outlined,
                  label: 'Tabla',
                  selected: value == _RegistrosViewMode.table,
                  onTap: () => onChanged(_RegistrosViewMode.table),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: DonLuisColors.primary.withValues(alpha: 0.14),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.06),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.format_list_numbered_rounded,
                  size: 18,
                  color: DonLuisColors.primary.withValues(alpha: 0.78),
                ),
                const SizedBox(width: 8),
                Text(
                  '$registrosLabel: $registrosCount',
                  style: TextStyle(
                    color: DonLuisColors.primary.withValues(alpha: 0.85),
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ViewModeButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _ViewModeButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final foreground = selected ? Colors.white : DonLuisColors.primary;
    return Material(
      color: selected ? DonLuisColors.primary : Colors.transparent,
      child: InkWell(
        onTap: selected ? null : onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: foreground),
              const SizedBox(width: 7),
              Text(
                label,
                style: TextStyle(
                  color: foreground,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RegistrosLiteralTableView extends StatefulWidget {
  final String templateKey;
  final List<_RegistroLoteGroup> groups;
  final Map<int, String> loteDescriptions;
  final int pageIndex;
  final int rowsPerPage;
  final ValueChanged<int> onPageChanged;
  final ValueChanged<int> onRowsPerPageChanged;
  final ValueChanged<Registro> onOpen;
  final void Function(Registro registro, int visualRef) onDelete;

  const _RegistrosLiteralTableView({
    required this.templateKey,
    required this.groups,
    required this.loteDescriptions,
    required this.pageIndex,
    required this.rowsPerPage,
    required this.onPageChanged,
    required this.onRowsPerPageChanged,
    required this.onOpen,
    required this.onDelete,
  });

  @override
  State<_RegistrosLiteralTableView> createState() =>
      _RegistrosLiteralTableViewState();
}

class _RegistrosLiteralTableViewState
    extends State<_RegistrosLiteralTableView> {
  String get templateKey => widget.templateKey;
  List<_RegistroLoteGroup> get groups => widget.groups;
  Map<int, String> get loteDescriptions => widget.loteDescriptions;
  int get pageIndex => widget.pageIndex;
  int get rowsPerPage => widget.rowsPerPage;
  ValueChanged<int> get onPageChanged => widget.onPageChanged;
  ValueChanged<int> get onRowsPerPageChanged => widget.onRowsPerPageChanged;
  ValueChanged<Registro> get onOpen => widget.onOpen;
  void Function(Registro registro, int visualRef) get onDelete =>
      widget.onDelete;

  final ScrollController _fitoHorizontalController = ScrollController();
  bool _syncingFitoHorizontal = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _alignFitoHorizontalPositions();
    });
  }

  @override
  void dispose() {
    _fitoHorizontalController.dispose();
    super.dispose();
  }

  bool _syncFitoHorizontalScroll(ScrollNotification notification) {
    if (_syncingFitoHorizontal ||
        _fitoHorizontalController.positions.length < 2) {
      return false;
    }

    if (notification.metrics.axis == Axis.vertical) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _alignFitoHorizontalPositions();
      });
      return false;
    }
    if (notification.metrics.axis != Axis.horizontal) return false;

    _syncingFitoHorizontal = true;
    for (final position in _fitoHorizontalController.positions.toList()) {
      final offset = notification.metrics.pixels
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble();
      if ((position.pixels - offset).abs() >= 0.5) {
        position.jumpTo(offset);
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncingFitoHorizontal = false;
    });
    return false;
  }

  void _alignFitoHorizontalPositions() {
    final positions = _fitoHorizontalController.positions.toList();
    if (positions.length < 2) return;

    final offset = positions.first.pixels;
    _syncingFitoHorizontal = true;
    for (final position in positions.skip(1)) {
      final targetOffset = offset
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble();
      if ((position.pixels - targetOffset).abs() >= 0.5) {
        position.jumpTo(targetOffset);
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncingFitoHorizontal = false;
    });
  }

  Widget _buildFitoStickyHeader(
    BuildContext context,
    List<_RegistroFieldColumn> fieldColumns,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: DonLuisColors.surfaceCard,
          borderRadius: BorderRadius.circular(12),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildDataTable(
                context: context,
                columns: [_metaColumn('Ref.', 128)],
                rows: const [],
              ),
              Expanded(
                child: SingleChildScrollView(
                  key: const PageStorageKey<String>(
                    'registros-fito-table-horizontal-header',
                  ),
                  controller: _fitoHorizontalController,
                  scrollDirection: Axis.horizontal,
                  child: _buildDataTable(
                    context: context,
                    columns: [
                      ..._metadataColumns(includeActions: false),
                      for (final col in fieldColumns) _fieldColumn(col),
                      _metaColumn('Acciones', 104),
                    ],
                    rows: const [],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final total = groups.fold<int>(
      0,
      (sum, group) => sum + group.registros.length,
    );
    final pageCount = (total + rowsPerPage - 1) ~/ rowsPerPage;
    final currentPage = pageIndex.clamp(0, pageCount > 0 ? pageCount - 1 : 0);
    final start = currentPage * rowsPerPage;
    final end = (start + rowsPerPage).clamp(0, total);
    final fieldColumns = _buildRegistroFieldColumns(
      templateKey,
      groups.expand((group) => group.registros),
    );
    final fixReferenceColumn = _isFitoTableTemplate(templateKey);
    final pageGroups =
        <({_RegistroLoteGroup group, List<Registro> registros})>[];
    var skip = start;
    var remaining = rowsPerPage;
    for (final group in groups) {
      if (remaining == 0) break;
      if (skip >= group.registros.length) {
        skip -= group.registros.length;
        continue;
      }
      final count = (group.registros.length - skip).clamp(0, remaining);
      pageGroups.add((
        group: group,
        registros: group.registros.sublist(skip, skip + count),
      ));
      remaining -= count;
      skip = 0;
    }

    return NotificationListener<ScrollNotification>(
      onNotification: fixReferenceColumn ? _syncFitoHorizontalScroll : null,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Wrap(
              spacing: 16,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('Muestras ${total == 0 ? 0 : start + 1}–$end de $total'),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Por página: '),
                    DropdownButton<int>(
                      value: rowsPerPage,
                      items: const [
                        DropdownMenuItem(value: 25, child: Text('25')),
                        DropdownMenuItem(value: 50, child: Text('50')),
                      ],
                      onChanged: (size) {
                        if (size != null) onRowsPerPageChanged(size);
                      },
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Página anterior',
                      onPressed: currentPage > 0
                          ? () => onPageChanged(currentPage - 1)
                          : null,
                      icon: const Icon(Icons.chevron_left),
                    ),
                    Text(
                      '${currentPage + 1} / ${pageCount == 0 ? 1 : pageCount}',
                    ),
                    IconButton(
                      tooltip: 'Página siguiente',
                      onPressed: currentPage + 1 < pageCount
                          ? () => onPageChanged(currentPage + 1)
                          : null,
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (fixReferenceColumn) _buildFitoStickyHeader(context, fieldColumns),
          Expanded(
            child: ListView.builder(
              key: PageStorageKey('registros-table-$currentPage-$rowsPerPage'),
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 80),
              itemCount: pageGroups.length,
              itemBuilder: (context, groupIndex) {
                final pageGroup = pageGroups[groupIndex];
                return _buildGroupTable(
                  context: context,
                  group: pageGroup.group,
                  registros: pageGroup.registros,
                  fieldColumns: fieldColumns,
                  fixReferenceColumn: fixReferenceColumn,
                  groupIndex: groupIndex,
                  groupCount: pageGroups.length,
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGroupTable({
    required BuildContext context,
    required _RegistroLoteGroup group,
    required List<Registro> registros,
    required List<_RegistroFieldColumn> fieldColumns,
    required bool fixReferenceColumn,
    required int groupIndex,
    required int groupCount,
  }) {
    return Padding(
      padding: EdgeInsets.only(bottom: groupIndex == groupCount - 1 ? 0 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _RegistroLoteHeader(group: group),
          const SizedBox(height: 8),
          DecoratedBox(
            decoration: BoxDecoration(
              color: DonLuisColors.surfaceCard,
              borderRadius: BorderRadius.circular(14),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.08),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: fixReferenceColumn
                  ? _buildFitoPinnedReferenceTable(
                      context: context,
                      group: group,
                      registros: registros,
                      fieldColumns: fieldColumns,
                    )
                  : Scrollbar(
                      child: SingleChildScrollView(
                        key: PageStorageKey<String>(
                          'registros-table-horizontal-${group.loteId ?? 'sin-lote'}',
                        ),
                        scrollDirection: Axis.horizontal,
                        child: _buildDataTable(
                          context: context,
                          columns: [
                            _metaColumn('Ref.', 128),
                            ..._metadataColumns(),
                            for (final col in fieldColumns) _fieldColumn(col),
                          ],
                          rows: [
                            for (var i = 0; i < registros.length; i++)
                              _buildRow(
                                context,
                                registros[i],
                                fieldColumns,
                                i,
                                group.visualRefFor(registros[i]),
                              ),
                          ],
                        ),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  DataColumn _metaColumn(String label, double width) {
    return DataColumn(
      label: SizedBox(
        width: width,
        child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis),
      ),
    );
  }

  List<DataColumn> _metadataColumns({bool includeActions = true}) => [
    _metaColumn('Creado', 76),
    _metaColumn('Ult. guardado', 96),
    _metaColumn('Estado', 112),
    _metaColumn('Codigo', 130),
    _metaColumn('Lote', 180),
    if (includeActions) _metaColumn('Acciones', 104),
  ];

  Widget _buildFitoPinnedReferenceTable({
    required BuildContext context,
    required _RegistroLoteGroup group,
    required List<Registro> registros,
    required List<_RegistroFieldColumn> fieldColumns,
  }) {
    final dataColumns = [
      ..._metadataColumns(includeActions: false),
      for (final col in fieldColumns) _fieldColumn(col),
      _metaColumn('Acciones', 104),
    ];
    final referenceRows = [
      for (var i = 0; i < registros.length; i++)
        _buildRow(
          context,
          registros[i],
          const [],
          i,
          group.visualRefFor(registros[i]),
          referenceOnly: true,
        ),
    ];
    final dataRows = [
      for (var i = 0; i < registros.length; i++)
        _buildRow(
          context,
          registros[i],
          fieldColumns,
          i,
          group.visualRefFor(registros[i]),
          omitReference: true,
        ),
    ];

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildDataTable(
          context: context,
          columns: [_metaColumn('Ref.', 128)],
          rows: referenceRows,
          fixedDataRowHeight: true,
          hideHeading: true,
        ),
        Expanded(
          child: Scrollbar(
            interactive: false,
            child: SingleChildScrollView(
              key: PageStorageKey<String>(
                'registros-fito-table-horizontal-${group.loteId ?? 'sin-lote'}',
              ),
              controller: _fitoHorizontalController,
              scrollDirection: Axis.horizontal,
              child: _buildDataTable(
                context: context,
                columns: dataColumns,
                rows: dataRows,
                fixedDataRowHeight: true,
                hideHeading: true,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDataTable({
    required BuildContext context,
    required List<DataColumn> columns,
    required List<DataRow> rows,
    bool fixedDataRowHeight = false,
    bool hideHeading = false,
  }) {
    return Theme(
      data: Theme.of(context).copyWith(
        dataTableTheme: DataTableThemeData(
          headingRowColor: WidgetStateProperty.all(
            DonLuisColors.primary.withValues(alpha: 0.08),
          ),
          dataTextStyle: const TextStyle(
            color: Color(0xFF1A1D21),
            fontSize: 12.5,
          ),
          headingTextStyle: const TextStyle(
            color: DonLuisColors.primary,
            fontWeight: FontWeight.w700,
            fontSize: 12.5,
          ),
          horizontalMargin: 12,
          columnSpacing: 14,
          dividerThickness: 1,
        ),
      ),
      child: DataTable(
        showCheckboxColumn: false,
        headingRowHeight: hideHeading ? 0 : 68,
        dataRowMinHeight: fixedDataRowHeight ? 64 : 50,
        dataRowMaxHeight: 64,
        columns: columns,
        rows: rows,
      ),
    );
  }

  DataColumn _fieldColumn(_RegistroFieldColumn col) {
    final sectionLabel = col.sectionLabel?.trim();
    return DataColumn(
      label: SizedBox(
        width: 150,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (sectionLabel != null && sectionLabel.isNotEmpty)
              Text(
                sectionLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: DonLuisColors.primary.withValues(alpha: 0.68),
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            Text(
              col.label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              softWrap: true,
              style: const TextStyle(fontSize: 12.5),
            ),
          ],
        ),
      ),
    );
  }

  DataRow _buildRow(
    BuildContext context,
    Registro registro,
    List<_RegistroFieldColumn> fieldColumns,
    int index,
    int visualRef, {
    bool referenceOnly = false,
    bool omitReference = false,
  }) {
    final payload = registro.normalizedPayload();
    final (loteLine, _) = _registroContextLines(registro, loteDescriptions);
    final ids = _isRegistroSynced(registro)
        ? 'Srv #${registro.serverId ?? '-'} / Ref. #$visualRef'
        : 'Ref. #$visualRef';

    return DataRow(
      key: ValueKey(registro.localId),
      color: WidgetStateProperty.all(
        index.isEven
            ? DonLuisColors.surfaceCard
            : DonLuisColors.surface.withValues(alpha: 0.6),
      ),
      onSelectChanged: (_) => onOpen(registro),
      cells: [
        if (!omitReference && !referenceOnly) _textCell(ids, 128, registro),
        if (referenceOnly) _textCell(ids, 128, registro),
        if (!referenceOnly) ...[
          _textCell(_formatRegistroCreatedTime(registro), 76, registro),
          _textCell(_formatRegistroUpdatedTime(registro), 96, registro),
          _textCell(_formatSyncLabel(registro), 112, registro),
          _textCell(registro.shortClientCode, 130, registro, monospace: true),
          _textCell(loteLine, 180, registro),
          for (final col in fieldColumns)
            _textCell(
              _formatTableValue(_payloadValueForColumn(payload, col)),
              150,
              registro,
            ),
          DataCell(
            SizedBox(
              width: 104,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Editar',
                    icon: const Icon(Icons.edit_outlined, size: 20),
                    color: DonLuisColors.primary.withValues(alpha: 0.78),
                    onPressed: () => onOpen(registro),
                  ),
                  IconButton(
                    tooltip: _isRegistroSynced(registro)
                        ? 'Eliminar en app y backend'
                        : 'Eliminar registro local',
                    icon: const Icon(Icons.delete_outline, size: 20),
                    color: DonLuisColors.primary.withValues(alpha: 0.68),
                    onPressed: () => onDelete(registro, visualRef),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  DataCell _textCell(
    String text,
    double width,
    Registro registro, {
    bool monospace = false,
  }) {
    return DataCell(
      SizedBox(
        width: width,
        child: Text(
          text,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12.5,
            fontFamily: monospace ? 'monospace' : null,
          ),
        ),
      ),
      onTap: () => onOpen(registro),
    );
  }
}

class _RegistrosLazyList extends StatelessWidget {
  final List<_RegistroLoteGroup> groups;
  final Map<int, String> loteDescriptions;
  final ValueChanged<Registro> onOpen;
  final void Function(Registro registro, int visualRef) onDelete;

  const _RegistrosLazyList({
    required this.groups,
    required this.loteDescriptions,
    required this.onOpen,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    // Los datos de índice son livianos. Cada tarjeta se crea sólo cuando
    // entra en el viewport, incluso si un lote contiene miles de muestras.
    final entries = <({_RegistroLoteGroup group, Registro? registro})>[
      for (final group in groups) ...[
        (group: group, registro: null),
        for (final registro in group.registros)
          (group: group, registro: registro),
      ],
    ];
    return ListView.builder(
      key: const PageStorageKey('registros-list'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 80),
      itemCount: entries.length,
      itemBuilder: (context, index) {
        final entry = entries[index];
        final registro = entry.registro;
        if (registro == null) {
          return Padding(
            padding: EdgeInsets.only(top: index == 0 ? 0 : 6, bottom: 8),
            child: _RegistroLoteHeader(group: entry.group),
          );
        }
        final visualRef = entry.group.visualRefFor(registro);
        return Padding(
          key: ValueKey(registro.localId),
          padding: const EdgeInsets.only(bottom: 8),
          child: _RegistroTile(
            registro: registro,
            visualRef: visualRef,
            loteDescriptions: loteDescriptions,
            onTap: () => onOpen(registro),
            onDelete: () => onDelete(registro, visualRef),
          ),
        );
      },
    );
  }
}

class _RegistroLoteHeader extends StatelessWidget {
  final _RegistroLoteGroup group;

  const _RegistroLoteHeader({required this.group});

  @override
  Widget build(BuildContext context) {
    final count = group.registros.length;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: DonLuisColors.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: DonLuisColors.primary.withValues(alpha: 0.16),
        ),
      ),
      child: Row(
        children: [
          Icon(
            Icons.location_on_outlined,
            size: 18,
            color: DonLuisColors.primary.withValues(alpha: 0.78),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              group.loteLine,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: DonLuisColors.primary,
                fontSize: 14,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: DonLuisColors.primary.withValues(alpha: 0.14),
              ),
            ),
            child: Text(
              '$count ${count == 1 ? 'registro' : 'registros'}',
              style: TextStyle(
                color: DonLuisColors.primary.withValues(alpha: 0.82),
                fontSize: 12,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RegistroTile extends StatelessWidget {
  final Registro registro;
  final int visualRef;
  final Map<int, String> loteDescriptions;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  const _RegistroTile({
    required this.registro,
    required this.visualRef,
    required this.loteDescriptions,
    required this.onTap,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final createdTime = _formatRegistroCreatedTime(registro);
    final updatedTime = _formatRegistroUpdatedTime(registro);
    final (loteLine, _) = _registroContextLines(registro, loteDescriptions);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Card(
          elevation: 2,
          shadowColor: Colors.black26,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                _StatusIcon(registro),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Text(
                            'Creado $createdTime',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: DonLuisColors.primary,
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            child: Text(
                              '·',
                              style: TextStyle(
                                fontSize: 15,
                                color: DonLuisColors.primary.withValues(
                                  alpha: 0.35,
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            child: Text(
                              loteLine,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _isRegistroSynced(registro)
                            ? 'Servidor #${registro.serverId} · Ref. #$visualRef'
                            : 'Ref. #$visualRef',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: DonLuisColors.primary.withValues(alpha: 0.78),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Ult. guardado: $updatedTime',
                        style: TextStyle(
                          fontSize: 12,
                          color: DonLuisColors.primary.withValues(alpha: 0.68),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Código: ${registro.displayClientCode}',
                        style: TextStyle(
                          fontSize: 11,
                          color: DonLuisColors.primary.withValues(alpha: 0.6),
                          fontFamily: 'monospace',
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (registro.syncError != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            'Error: ${registro.syncError}',
                            style: TextStyle(
                              fontSize: 12,
                              color: DonLuisColors.primary.withValues(
                                alpha: 0.9,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline),
                  tooltip: _isRegistroSynced(registro)
                      ? 'Eliminar en app y backend'
                      : 'Eliminar registro local',
                  color: DonLuisColors.primary.withValues(alpha: 0.7),
                  onPressed: onDelete,
                ),
                Icon(
                  Icons.chevron_right,
                  color: DonLuisColors.primary.withValues(alpha: 0.6),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusIcon extends StatelessWidget {
  final Registro registro;
  const _StatusIcon(this.registro);

  @override
  Widget build(BuildContext context) {
    // Si ya tiene serverId, prioriza icono de sincronizado aunque el syncStatus
    // no se haya actualizado por alguna razón.
    if (registro.serverId != null) {
      return Icon(Icons.cloud_done, color: DonLuisColors.secondary, size: 24);
    }

    switch (registro.syncStatus) {
      case SyncStatus.local:
        return const Icon(Icons.edit, color: Colors.grey, size: 24);
      case SyncStatus.pending:
        return Icon(Icons.cloud_upload, color: DonLuisColors.accent, size: 24);
      case SyncStatus.synced:
        return Icon(Icons.cloud_done, color: DonLuisColors.secondary, size: 24);
      case SyncStatus.failed:
        return const Icon(Icons.error, color: Color(0xFFB3261E), size: 24);
    }
  }
}
