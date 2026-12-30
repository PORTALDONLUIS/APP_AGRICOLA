import 'tic_surface.dart';
import 'tic_scan.dart';
import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'tic_repository.dart';
import 'tic_form.dart';

const ticGreen = Color(0xff168375);

class TicListPage extends ConsumerStatefulWidget {
  const TicListPage({
    super.key,
    required this.resource,
    required this.title,
    this.pick = false,
    this.operations = const [],
    this.operation,
    this.extraQuery = const {},
    this.worker = const {},
    this.initialQuery = '',
  });
  final String resource, title, initialQuery;
  final bool pick;
  final String? operation;
  final Map<String, dynamic> extraQuery;
  final Map<String, dynamic> worker;
  final List<Map<String, dynamic>> operations;
  @override
  ConsumerState<TicListPage> createState() => _TicListPageState();
}

class _TicListPageState extends ConsumerState<TicListPage> {
  List<Map<String, dynamic>> items = [];
  int page = 1, pages = 1, total = 0, generation = 0;
  bool loading = true;
  String query = '', error = '', statusFilter = '';
  Timer? timer;
  final search = TextEditingController();
  @override
  void initState() {
    super.initState();
    if (widget.initialQuery.trim().isNotEmpty) {
      query = widget.initialQuery.trim();
      search.text = query;
    }
    load();
  }

  @override
  void dispose() {
    timer?.cancel();
    search.dispose();
    super.dispose();
  }

  Future<void> load() async {
    final seq = ++generation;
    setState(() {
      loading = true;
      error = '';
    });
    try {
      final result = await ref
          .read(ticRepositoryProvider)
          .get(widget.resource, {
            ...widget.extraQuery,
            'q': query,
            'page': page,
            'page_size': 15,
            if (widget.pick && widget.resource == 'trabajadores')
              'habilitados': '1',
            if (widget.resource == 'equipos' && statusFilter == 'disponibles')
              'disponibles': '1',
            if (widget.resource == 'equipos' && statusFilter == 'asignados')
              'asignados': '1',
            if (widget.resource == 'equipos' &&
                statusFilter == 'informe_abierto')
              'informe_abierto': '1',
            if (widget.resource == 'trabajadores' &&
                !widget.pick &&
                statusFilter.isNotEmpty)
              'estado': statusFilter,
            if (widget.resource == 'recursos' &&
                !widget.pick &&
                statusFilter.isNotEmpty)
              'tipo': statusFilter,
          });
      if (!mounted || seq != generation) return;
      setState(() {
        items = (result['items'] as List)
            .map((o) => Map<String, dynamic>.from(o as Map))
            .toList();
        pages = (result['pages'] as num).toInt();
        total = (result['total'] as num? ?? items.length).toInt();
      });
    } catch (e) {
      if (mounted && seq == generation) setState(() => error = ticError(e));
    } finally {
      if (mounted && seq == generation) setState(() => loading = false);
    }
  }

  void searchChanged(String text) {
    query = text.trim();
    page = 1;
    generation++; // Invalida la respuesta anterior también durante el debounce.
    timer?.cancel();
    timer = Timer(const Duration(milliseconds: 350), load);
    setState(() {});
  }

  Future<void> scanSearch() async {
    final code = await scanTicCode(context);
    if (!mounted || code == null) return;
    search.text = code;
    searchChanged(code);
  }

  Future<void> open(Map<String, dynamic> item) async {
    if (widget.pick) {
      if (widget.resource == 'trabajadores' && item['canReceive'] != true) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Completa área, cargo y empresa de este trabajador antes de asignarle.',
            ),
          ),
        );
        return;
      }
      Navigator.pop(context, item);
      return;
    }
    if (widget.operation == 'informe_cerrar') {
      final openId = '${item['openReportId'] ?? ''}';
      final openCount = (item['openReportsCount'] as num?)?.toInt() ?? 0;
      if (openId.isNotEmpty &&
          openCount <= 1 &&
          item['canCloseReport'] == true) {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) =>
                TicFormPage(operation: 'informe_cerrar', target: openId),
          ),
        );
      } else {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => TicEquipmentPage(
              id: '${item['id']}',
              operations: widget.operations,
            ),
          ),
        );
      }
    } else if (widget.operation != null) {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => TicFormPage(
            operation: widget.operation!,
            target: '${item['id']}',
          ),
        ),
      );
    } else if (widget.resource == 'equipos') {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => TicEquipmentPage(
            id: '${item['id']}',
            operations: widget.operations,
          ),
        ),
      );
    } else if (widget.resource == 'documentos') {
      final receipt = Map<String, dynamic>.from(item['document'] as Map);
      final eqLabel = '${item['equipmentLabel'] ?? ''}'.trim();
      final assignedTo = '${item['assignedTo'] ?? ''}'.trim();
      final area = '${item['area'] ?? ''}'.trim();
      final subject = '${item['reportSubject'] ?? ''}'.trim();
      final detailLines = <String>[
        if (eqLabel.isNotEmpty) 'Equipo: $eqLabel',
        if (assignedTo.isNotEmpty)
          'Asignado a: $assignedTo${area.isNotEmpty ? ' · $area' : ''}',
        if (subject.isNotEmpty) 'Detalle: $subject',
        ...(receipt['messages'] as List? ?? []).map((e) => '$e'),
      ];
      await showDialog<void>(
        context: context,
        builder: (ctx) => TicDialog(
          title: Text('${item['title'] ?? receipt['title']}'),
          content: Text(detailLines.join('\n')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cerrar'),
            ),
            if (receipt['canClose'] == true &&
                receipt['annulled'] != true &&
                '${receipt['pdf'] ?? ''}'.startsWith('informe/'))
              FilledButton.icon(
                icon: const Icon(Icons.task_alt),
                label: const Text('Cerrar informe'),
                onPressed: () async {
                  Navigator.pop(ctx);
                  final reportId = '${receipt['reportId'] ?? ''}'.isNotEmpty
                      ? '${receipt['reportId']}'
                      : '${receipt['pdf']}'.split('/').last;
                  await Navigator.push<void>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => TicFormPage(
                        operation: 'informe_cerrar',
                        target: reportId,
                      ),
                    ),
                  );
                },
              ),
            if (('${receipt['pdf'] ?? ''}'.startsWith('acta/') ||
                    '${receipt['pdf'] ?? ''}'.startsWith('informe/')) &&
                receipt['annulled'] != true)
              TextButton.icon(
                icon: const Icon(Icons.edit_outlined),
                label: const Text('Corregir datos, fecha y firmas'),
                onPressed: () async {
                  Navigator.pop(ctx);
                  await Navigator.push<void>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => TicFormPage(
                        operation: '${receipt['pdf']}'.startsWith('acta/')
                            ? 'acta_editar'
                            : 'informe_editar',
                        target: '${receipt['pdf']}'.split('/').last,
                      ),
                    ),
                  );
                },
              ),
            if ('${receipt['equipmentId'] ?? ''}'.isNotEmpty &&
                receipt['annulled'] != true)
              TextButton.icon(
                icon: const Icon(Icons.delete_outline),
                label: const Text('Anular desde el último movimiento'),
                onPressed: () async {
                  Navigator.pop(ctx);
                  await Navigator.push<void>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => TicFormPage(
                        operation: 'equipo_corregir',
                        target: '${receipt['equipmentId']}',
                      ),
                    ),
                  );
                },
              ),
            if ('${receipt['pdf'] ?? ''}'.isNotEmpty)
              FilledButton.icon(
                onPressed: () =>
                    share('${receipt['pdf']}', '${receipt['title']}'),
                icon: const Icon(Icons.picture_as_pdf),
                label: const Text('Compartir PDF'),
              ),
          ],
        ),
      );
    } else {
      final worker = widget.resource == 'trabajadores';
      final ops = widget.operations
          .where((o) => o['target'] == (worker ? 'trabajador' : 'recurso'))
          .toList();
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (ctx) => TicSafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${item['title']}',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text('${item['subtitle']}'),
                for (final op in ops)
                  ListTile(
                    leading: Icon(
                      '${op['id']}'.endsWith('_corregir')
                          ? Icons.delete_outline
                          : Icons.edit_note,
                    ),
                    title: Text('${op['title']}'),
                    onTap: () {
                      Navigator.pop(ctx);
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => TicFormPage(
                            operation: '${op['id']}',
                            target: '${item['id']}',
                          ),
                        ),
                      ).then((_) => load());
                    },
                  ),
                if (worker)
                  ListTile(
                    leading: const Icon(Icons.devices),
                    title: const Text('Ver todo lo asignado'),
                    subtitle: const Text(
                      'Consultar equipos y realizar acciones',
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      workerEquipment(item);
                    },
                  ),
                ListTile(
                  leading: const Icon(Icons.picture_as_pdf),
                  title: Text(
                    worker
                        ? 'Todo lo asignado · compartir PDF'
                        : 'Ficha e historial · compartir PDF',
                  ),
                  onTap: () => share(
                    '${worker ? 'trabajador' : 'recurso'}/${item['id']}',
                    '${item['title']}',
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (mounted) load();
  }

  Future<void> workerEquipment(Map<String, dynamic> worker) async {
    try {
      final catalog = await ref.read(ticRepositoryProvider).catalog();
      if (!mounted) return;
      final operations = (catalog['operations'] as List)
          .map((o) => Map<String, dynamic>.from(o as Map))
          .toList();
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => TicListPage(
            resource: 'equipos',
            title: 'Equipos de ${worker['title']}',
            extraQuery: {'trabajador_id': '${worker['id']}'},
            operations: operations,
            worker: worker,
          ),
        ),
      );
      if (mounted) load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(ticError(e))));
      }
    }
  }

  Future<void> assignToWorker() async {
    final equipment = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(
        builder: (_) => const TicListPage(
          resource: 'equipos',
          title: 'Seleccionar equipo disponible',
          pick: true,
          extraQuery: {'disponibles': '1'},
        ),
      ),
    );
    if (equipment == null || !mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => TicFormPage(
          operation: 'entrega',
          target: '${equipment['id']}',
          initialValues: {
            'persona_id': widget.worker['id'],
            'persona_nombre': widget.worker['title'],
            'trabajador': widget.worker['title'],
            'documento': widget.worker['dni'],
            'area': widget.worker['area'],
          },
        ),
      ),
    );
    if (mounted) load();
  }

  Future<void> share(String pdf, String title) async {
    try {
      await ref.read(ticRepositoryProvider).sharePdf(pdf, title);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(ticError(e))));
      }
    }
  }

  @override
  Widget build(BuildContext context) => TicScaffold(
    appBar: AppBar(
      title: Text(widget.title),
      actions: [
        if (!widget.pick &&
            widget.operation == null &&
            widget.worker.isEmpty &&
            widget.resource == 'equipos' &&
            widget.operations.any((op) => op['id'] == 'equipo_nuevo'))
          IconButton(
            tooltip: 'Registrar nuevo equipo',
            icon: const Icon(Icons.add_circle_outline),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const TicFormPage(operation: 'equipo_nuevo'),
              ),
            ).then((_) => load()),
          ),
        if (!widget.pick &&
            widget.operation == null &&
            widget.resource == 'trabajadores' &&
            widget.operations.any((op) => op['id'] == 'trabajador_nuevo'))
          IconButton(
            tooltip: 'Matricular trabajador',
            icon: const Icon(Icons.person_add_outlined),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) =>
                    const TicFormPage(operation: 'trabajador_nuevo'),
              ),
            ).then((_) => load()),
          ),
        if (!widget.pick &&
            widget.operation == null &&
            widget.resource == 'recursos' &&
            widget.operations.any((op) => op['id'] == 'recurso_nuevo'))
          IconButton(
            tooltip: 'Registrar repuesto, insumo o servicio',
            icon: const Icon(Icons.add_circle_outline),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const TicFormPage(operation: 'recurso_nuevo'),
              ),
            ).then((_) => load()),
          ),
        if (widget.worker.isNotEmpty &&
            widget.worker['canReceive'] == true &&
            widget.operations.any((op) => op['id'] == 'entrega'))
          IconButton(
            tooltip: 'Asignar equipo a este trabajador',
            icon: const Icon(Icons.add_to_queue),
            onPressed: assignToWorker,
          ),
      ],
    ),
    body: Column(
      children: [
        if (widget.resource != 'documentos')
          Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
              controller: search,
              decoration: InputDecoration(
                hintText: 'Código, serie, IMEI, nombre o descripción',
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (search.text.isNotEmpty)
                      IconButton(
                        tooltip: 'Limpiar búsqueda',
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          search.clear();
                          searchChanged('');
                        },
                      ),
                    IconButton(
                      tooltip: 'Leer QR o código de barras',
                      icon: const Icon(Icons.qr_code_scanner),
                      onPressed: scanSearch,
                    ),
                  ],
                ),
                prefixIcon: const Icon(Icons.search),
                border: const OutlineInputBorder(),
              ),
              onChanged: searchChanged,
              onSubmitted: (_) {
                timer?.cancel();
                load();
              },
            ),
          ),
        if (!widget.pick &&
            widget.worker.isEmpty &&
            widget.operation != 'informe_cerrar' &&
            (widget.resource == 'equipos' ||
                widget.resource == 'trabajadores' ||
                widget.resource == 'recursos'))
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Row(
              children: [
                for (final chip
                    in widget.resource == 'equipos'
                        ? const [
                            ('', 'Todos'),
                            ('disponibles', 'Disponibles'),
                            ('asignados', 'Asignados'),
                            ('informe_abierto', 'Informe abierto'),
                          ]
                        : widget.resource == 'recursos'
                        ? const [
                            ('', 'Todos'),
                            ('consumible', 'Repuestos e insumos'),
                            ('componentes', 'RAM y Discos'),
                            ('pantallas', 'Pantallas'),
                            ('baterias', 'Baterías'),
                            ('cargadores', 'Cargadores'),
                            ('accesorios', 'Accesorios'),
                            ('toners', 'Tóners y tintas'),
                            ('linea', 'Líneas'),
                            ('correo', 'Correos'),
                          ]
                        : const [
                            ('', 'Todos'),
                            ('activos', 'Habilitados'),
                            ('cesados', 'Cesados'),
                            ('cesados_con_activos', '⚠ Cesados con activos'),
                          ])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(chip.$2),
                      selected: statusFilter == chip.$1,
                      onSelected: (_) {
                        setState(() {
                          statusFilter = chip.$1;
                          page = 1;
                        });
                        load();
                      },
                    ),
                  ),
              ],
            ),
          ),
        if (error.isNotEmpty)
          Padding(padding: const EdgeInsets.all(16), child: Text(error)),
        if (loading) const LinearProgressIndicator(),
        Expanded(
          child: RefreshIndicator(
            onRefresh: load,
            child: items.isEmpty && !loading
                ? ListView(
                    children: const [
                      SizedBox(height: 100),
                      Center(
                        child: Text('No hay registros para esta búsqueda.'),
                      ),
                    ],
                  )
                : ListView.builder(
                    itemCount: items.length,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    itemBuilder: (_, i) => Card(
                      child: ListTile(
                        title: Text('${items[i]['title']}'),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (widget.resource == 'equipos')
                              Text(
                                'Serie: ${items[i]['serial'] ?? 'No registrada'}',
                                style: const TextStyle(
                                  color: Colors.black,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            if ('${items[i]['imei'] ?? ''}'.isNotEmpty)
                              Text('IMEI: ${items[i]['imei']}'),
                            Text('${items[i]['subtitle']}'),
                            if ('${items[i]['company'] ?? ''}'.isNotEmpty)
                              Text('${items[i]['company']}'),
                            if (widget.resource == 'equipos')
                              Text(
                                '${items[i]['assignedTo'] ?? ''}'.isNotEmpty
                                    ? 'Asignado a: ${items[i]['assignedTo']}${'${items[i]['area'] ?? ''}'.isNotEmpty ? ' · ${items[i]['area']}' : ''}'
                                    : 'Sin asignación',
                                style: TextStyle(
                                  color: '${items[i]['assignedTo'] ?? ''}'.isNotEmpty
                                      ? const Color(0xff0f5132)
                                      : const Color(0xff64748b),
                                  fontWeight: FontWeight.w600,
                                  fontSize: 12.5,
                                ),
                              ),
                            if (widget.resource == 'documentos') ...[
                              if ('${items[i]['equipmentLabel'] ?? ''}'.isNotEmpty)
                                Text(
                                  '${items[i]['equipmentLabel']}',
                                  style: const TextStyle(
                                    color: Colors.black,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              if ('${items[i]['assignedTo'] ?? ''}'.isNotEmpty)
                                Text(
                                  'Asignado a: ${items[i]['assignedTo']}${'${items[i]['area'] ?? ''}'.isNotEmpty ? ' · ${items[i]['area']}' : ''}',
                                  style: const TextStyle(
                                    color: Color(0xff0f5132),
                                    fontWeight: FontWeight.w600,
                                    fontSize: 12.5,
                                  ),
                                ),
                              if ('${items[i]['reportSubject'] ?? ''}'.isNotEmpty)
                                Text(
                                  '${items[i]['reportSubject']}',
                                  style: const TextStyle(fontSize: 12.5),
                                ),
                            ],
                            if (widget.resource == 'equipos' &&
                                '${items[i]['openReportId'] ?? ''}'.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Text(
                                  ((items[i]['openReportsCount'] as num?)
                                                  ?.toInt() ??
                                              1) >
                                          1
                                      ? 'Informe abierto (${items[i]['openReportsCount']} pendientes): ${items[i]['openReportTitle']}'
                                      : 'Informe abierto #${items[i]['openReportId']}: ${items[i]['openReportTitle']}',
                                  style: const TextStyle(
                                    color: Color(0xffb45309),
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            if (widget.resource == 'documentos' &&
                                (items[i]['document'] as Map?)?['canClose'] ==
                                    true)
                              const Padding(
                                padding: EdgeInsets.only(top: 4),
                                child: Text(
                                  'Informe abierto · pendiente de cierre',
                                  style: TextStyle(
                                    color: Color(0xffb45309),
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            if (widget.resource == 'trabajadores') ...[
                              Text(
                                'Custodia: ${items[i]['activeEquipmentCount'] ?? 0} eq. · ${items[i]['activeResourceCount'] ?? 0} rec.',
                                style: const TextStyle(fontSize: 12),
                              ),
                              if (items[i]['active'] == false &&
                                  (((items[i]['activeEquipmentCount'] as num?) ?? 0) > 0 ||
                                      ((items[i]['activeResourceCount'] as num?) ?? 0) > 0))
                                const Text(
                                  '⚠ Cesado con activos pendientes',
                                  style: TextStyle(
                                    color: Colors.red,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12,
                                  ),
                                ),
                            ],
                          ],
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => open(items[i]),
                      ),
                    ),
                  ),
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  onPressed: !loading && page > 1
                      ? () {
                          page--;
                          load();
                        }
                      : null,
                  icon: const Icon(Icons.chevron_left),
                ),
                Text('Página $page de $pages · $total registros'),
                IconButton(
                  onPressed: !loading && page < pages
                      ? () {
                          page++;
                          load();
                        }
                      : null,
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

class TicEquipmentPage extends ConsumerStatefulWidget {
  const TicEquipmentPage({
    super.key,
    required this.id,
    required this.operations,
  });
  final String id;
  final List<Map<String, dynamic>> operations;
  @override
  ConsumerState<TicEquipmentPage> createState() => _TicEquipmentPageState();
}

class _TicEquipmentPageState extends ConsumerState<TicEquipmentPage> {
  Map<String, dynamic>? data;
  String error = '';
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final result = await ref
          .read(ticRepositoryProvider)
          .get('detalle/${widget.id}');
      if (mounted) {
        setState(() {
          data = result;
          error = '';
        });
      }
    } catch (e) {
      if (mounted &&
          data != null &&
          e is DioException &&
          e.response?.statusCode == 404) {
        Navigator.pop(context, true);
        return;
      }
      if (mounted) setState(() => error = ticError(e));
    }
  }

  Future<void> form(String op, String id) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => TicFormPage(operation: op, target: id),
      ),
    );
    if (mounted) load();
  }

  Future<void> share(String reference) async {
    try {
      await ref
          .read(ticRepositoryProvider)
          .sharePdf(reference, '${data?['title'] ?? 'Documento TIC'}');
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(ticError(e))));
      }
    }
  }

  @override
  Widget build(BuildContext context) => TicScaffold(
    appBar: AppBar(
      title: Text('${data?['title'] ?? 'Equipo'}'),
      actions: [IconButton(onPressed: load, icon: const Icon(Icons.refresh))],
    ),
    body: data == null
        ? Center(
            child: error.isEmpty
                ? const CircularProgressIndicator()
                : Text(error),
          )
        : ListView(
            padding: const EdgeInsets.all(18),
            children: [
              Card(
                color: const Color(0xffe8f3ef),
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${data!['title']}',
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text('${data!['subtitle']}'),
                      const SizedBox(height: 8),
                      Text('Custodia: ${data!['status']}'),
                      Text(
                        'Responsable: ${'${data!['assignedTo'] ?? ''}'.isEmpty ? 'Sin asignación' : '${data!['assignedTo']}${'${data!['area'] ?? ''}'.isNotEmpty ? ' · ${data!['area']}' : ''}'}',
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              for (final raw in (data!['reports'] as List).where(
                (r) => (r as Map)['canClose'] == true,
              ))
                Builder(
                  builder: (_) {
                    final openReport = raw as Map;
                    return Card(
                      color: const Color(0xfffff7ed),
                      margin: const EdgeInsets.only(bottom: 10),
                      child: ListTile(
                        leading: const Icon(
                          Icons.pending_actions,
                          color: Color(0xffb45309),
                        ),
                        title: Text(
                          'Informe abierto #${openReport['id']} · ${openReport['title']}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          '${'${openReport['type'] ?? ''}'.isNotEmpty ? '${openReport['type']} · ' : ''}Pendiente de diagnóstico y cierre',
                        ),
                        trailing: FilledButton(
                          onPressed: () =>
                              form('informe_cerrar', '${openReport['id']}'),
                          child: const Text('Cerrar'),
                        ),
                        onTap: () =>
                            form('informe_cerrar', '${openReport['id']}'),
                      ),
                    );
                  },
                ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => share('equipo/${widget.id}'),
                    icon: const Icon(Icons.picture_as_pdf),
                    label: const Text('PDF del equipo'),
                  ),
                  if ('${data!['assignmentId']}'.isNotEmpty)
                    OutlinedButton.icon(
                      onPressed: () => share('acta/${data!['assignmentId']}'),
                      icon: const Icon(Icons.draw),
                      label: const Text('Acta de entrega'),
                    ),
                  if ('${data!['lastReturnId'] ?? ''}'.isNotEmpty)
                    OutlinedButton.icon(
                      onPressed: () => share('acta/${data!['lastReturnId']}'),
                      icon: const Icon(Icons.assignment_return_outlined),
                      label: const Text('PDF última devolución'),
                    ),
                  if ('${data!['lastReturnId'] ?? ''}'.isNotEmpty &&
                      data!['canEditReturn'] == true)
                    OutlinedButton.icon(
                      onPressed: () =>
                          form('acta_editar', '${data!['lastReturnId']}'),
                      icon: const Icon(Icons.edit_note_outlined),
                      label: const Text('Editar devolución'),
                    ),
                ],
              ),
              if ('${data!['lastReturnId'] ?? ''}'.isNotEmpty &&
                  '${data!['lastReturnNote'] ?? ''}'.trim().isNotEmpty)
                Card(
                  color: const Color(0xfff1f8f6),
                  margin: const EdgeInsets.only(top: 10),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Última devolución${'${data!['lastReturnBy'] ?? ''}'.trim().isNotEmpty ? ' · ${data!['lastReturnBy']}' : ''}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            color: Color(0xff0f4c43),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text('${data!['lastReturnNote']}'),
                      ],
                    ),
                  ),
                ),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  'Acciones',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                ),
              ),
              for (final op in widget.operations.where(
                (o) => o['target'] == 'equipo',
              ))
                Card(
                  child: ListTile(
                    leading: Icon(
                      '${op['id']}'.endsWith('_corregir')
                          ? Icons.delete_outline
                          : op['id'] == 'entregar_accesorio'
                          ? Icons.inventory_2_outlined
                          : op['id'] == 'rescatar_pieza'
                          ? Icons.recycling_outlined
                          : op['id'] == 'componentes'
                          ? Icons.memory_outlined
                          : op['id'] == 'entrega'
                          ? Icons.assignment_turned_in_outlined
                          : op['id'] == 'devolucion'
                          ? Icons.assignment_return_outlined
                          : op['id'] == 'informe_nuevo'
                          ? Icons.build_outlined
                          : op['id'] == 'equipo_editar'
                          ? Icons.edit_outlined
                          : Icons.assignment_outlined,
                    ),
                    title: Text(
                      op['id'] == 'equipo_corregir'
                          ? 'Eliminar equipo / anular movimiento'
                          : '${op['title']}',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => form('${op['id']}', widget.id),
                  ),
                ),
              ExpansionTile(
                title: const Text('Ficha del equipo'),
                children: [
                  for (final raw in data!['details'] as List? ?? [])
                    Builder(
                      builder: (_) {
                        final field = raw as Map;
                        return ListTile(
                          title: Text('${field['label']}'),
                          subtitle: Text('${field['value']}'),
                        );
                      },
                    ),
                ],
              ),
              if ((data!['ram'] as List? ?? []).isNotEmpty ||
                  (data!['disks'] as List? ?? []).isNotEmpty)
                ExpansionTile(
                  initiallyExpanded: true,
                  title: const Text('RAM y almacenamiento'),
                  children: [
                    for (final key in ['ram', 'disks']) ...[
                      for (final item in data![key] as List)
                        ListTile(
                          leading: Icon(
                            key == 'ram'
                                ? Icons.memory_outlined
                                : Icons.storage_outlined,
                          ),
                          title: Text(
                            '${key == 'ram' ? 'RAM' : 'Disco'} · ${(item as Map)['capacidad_gb']} GB',
                          ),
                          subtitle: Text(
                            [
                              '${item['tipo'] ?? ''}',
                              '${item['velocidad'] ?? ''}',
                              '${item['interfaz'] ?? ''}',
                              if ('${item['serie'] ?? ''}'.trim().isNotEmpty)
                                'S/N ${item['serie']}',
                            ].where((s) => s.trim().isNotEmpty).join(' · '),
                          ),
                        ),
                    ],
                    if (widget.operations.any((o) => o['id'] == 'componentes'))
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: OutlinedButton.icon(
                            icon: const Icon(Icons.tune, size: 18),
                            label: const Text('Gestionar RAM / Discos'),
                            onPressed: () => form('componentes', widget.id),
                          ),
                        ),
                      ),
                  ],
                ),
              ExpansionTile(
                title: const Text('Informes'),
                initiallyExpanded: true,
                children: [
                  for (final raw in data!['reports'] as List)
                    Builder(
                      builder: (context) {
                        final item = raw as Map;
                        final canClose = item['canClose'] == true;
                        final reportType = '${item['type'] ?? ''}';
                        final closedBy = '${item['closedBy'] ?? ''}';
                        return ListTile(
                          title: Text('#${item['id']} · ${item['title']}'),
                          subtitle: Text(
                            item['closed'] == true
                                ? '${reportType.isNotEmpty ? '$reportType · ' : ''}Cerrado${closedBy.isNotEmpty ? ' · Realizado por: $closedBy' : ''}'
                                : '${reportType.isNotEmpty ? '$reportType · ' : ''}Abierto · requiere atención',
                          ),
                          onTap: canClose
                              ? () => form('informe_cerrar', '${item['id']}')
                              : () => share('informe/${item['id']}'),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (canClose)
                                FilledButton.tonal(
                                  onPressed: () => form(
                                    'informe_cerrar',
                                    '${item['id']}',
                                  ),
                                  child: const Text('Cerrar'),
                                ),
                              PopupMenuButton<String>(
                                onSelected: (value) {
                                  if (value == 'pdf') {
                                    share('informe/${item['id']}');
                                  } else {
                                    form('informe_cerrar', '${item['id']}');
                                  }
                                },
                                itemBuilder: (_) => [
                                  const PopupMenuItem(
                                    value: 'pdf',
                                    child: Text('Compartir PDF'),
                                  ),
                                  if (canClose)
                                    const PopupMenuItem(
                                      value: 'close',
                                      child: Text('Diagnóstico y cierre'),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                ],
              ),
              ExpansionTile(
                title: const Text('Historial reciente'),
                children: [
                  for (final raw in data!['history'] as List)
                    Builder(
                      builder: (_) {
                        final m = raw as Map;
                        return ListTile(
                          title: Text('${m['title']}'),
                          subtitle: Text('${m['date']}\n${m['text']}'),
                        );
                      },
                    ),
                ],
              ),
            ],
          ),
  );
}

class TicReportsPage extends ConsumerStatefulWidget {
  const TicReportsPage({super.key});
  @override
  ConsumerState<TicReportsPage> createState() => _TicReportsPageState();
}

class _TicReportsPageState extends ConsumerState<TicReportsPage> {
  String type = 'inventario', company = '', q = '', error = '';
  final selectedTypes = <String>{};
  final selectedAreas = <String>{};
  static const defaultEquipmentTypes = <Map<String, String>>[
    {'value': 'celular', 'label': 'Celulares'},
    {'value': 'tablet', 'label': 'Tablets'},
    {'value': 'pda', 'label': 'PDA'},
    {'value': 'laptop', 'label': 'Laptops'},
    {'value': 'pc', 'label': 'PC'},
    {'value': 'monitor', 'label': 'Monitores'},
    {'value': 'impresora', 'label': 'Impresoras'},
    {'value': 'radio', 'label': 'Radios'},
    {'value': 'periferico', 'label': 'Periféricos'},
    {'value': 'servidor', 'label': 'Servidores'},
    {'value': 'ups', 'label': 'UPS'},
  ];
  final search = TextEditingController();
  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  bool busy = false;
  DateTime? from, to;
  Future<void> share() async {
    setState(() {
      busy = true;
      error = '';
    });
    try {
      const reportLabels = <String, String>{
        'inventario': 'Inventario general',
        'asignaciones': 'Por trabajador',
        'historial': 'Historial de entregas',
        'tecnico': 'Informes',
      };
      await ref
          .read(ticRepositoryProvider)
          .sharePdf(
            'reporte/$type',
            'Reporte TIC · ${reportLabels[type] ?? type}',
            query: {
              'q': q,
              'empresa': company,
              if (selectedAreas.isNotEmpty) 'area': selectedAreas.join(','),
              if (selectedTypes.isNotEmpty) 'tipo': selectedTypes.join(','),
              if (from != null)
                'desde': from!.toIso8601String().split('T').first,
              if (to != null) 'hasta': to!.toIso8601String().split('T').first,
            },
          );
    } catch (e) {
      if (mounted) setState(() => error = ticError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => TicScaffold(
    appBar: AppBar(title: const Text('Reportes TIC')),
    body: ListView(
      padding: const EdgeInsets.all(18),
      children: [
        const Text(
          'PDF corporativo con indicadores y gráficas. Máximo 500 filas por reporte; utiliza filtros para mantenerlo claro.',
        ),
        const SizedBox(height: 18),
        DropdownButtonFormField<String>(
          dropdownColor: Colors.white,
          style: const TextStyle(color: Colors.black, fontSize: 16),
          initialValue: type,
          decoration: const InputDecoration(
            labelText: 'Reporte',
            border: OutlineInputBorder(),
          ),
          items: const [
            DropdownMenuItem(value: 'inventario', child: Text('Inventario general')),
            DropdownMenuItem(
              value: 'asignaciones',
              child: Text('Por trabajador'),
            ),
            DropdownMenuItem(
              value: 'historial',
              child: Text('Historial de entregas'),
            ),
            DropdownMenuItem(
              value: 'tecnico',
              child: Text('Informes'),
            ),
          ],
          onChanged: busy ? null : (v) => setState(() => type = v!),
        ),
        const SizedBox(height: 16),
        DropdownButtonFormField<String>(
          dropdownColor: Colors.white,
          style: const TextStyle(color: Colors.black, fontSize: 16),
          initialValue: company,
          decoration: const InputDecoration(
            labelText: 'Empresa',
            border: OutlineInputBorder(),
          ),
          items: const [
            DropdownMenuItem(value: '', child: Text('Todas')),
            DropdownMenuItem(value: 'don-luis', child: Text('Don Luis')),
            DropdownMenuItem(value: 'campo-verde', child: Text('Campo Verde')),
            DropdownMenuItem(value: 'ajs', child: Text('AJS')),
          ],
          onChanged: busy ? null : (v) => setState(() => company = v!),
        ),
        const SizedBox(height: 16),
        Text(
          selectedAreas.isEmpty
              ? 'Área del responsable: Todas'
              : 'Área del responsable (${selectedAreas.length} seleccionadas)',
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            FilterChip(
              label: const Text('Todas'),
              selected: selectedAreas.isEmpty,
              onSelected: busy ? null : (_) => setState(() => selectedAreas.clear()),
            ),
            for (final value
                in (ref.watch(ticCatalogProvider).asData?.value['areas']
                        as List? ??
                    []))
              Builder(
                builder: (_) {
                  final areaLabel = value.toString();
                  final active = selectedAreas.contains(areaLabel);
                  return FilterChip(
                    label: Text(areaLabel),
                    selected: active,
                    onSelected: busy
                        ? null
                        : (v) => setState(() {
                              if (v) {
                                selectedAreas.add(areaLabel);
                              } else {
                                selectedAreas.remove(areaLabel);
                              }
                            }),
                  );
                },
              ),
          ],
        ),
        const SizedBox(height: 16),
        Text(
          selectedTypes.isEmpty
              ? 'Tipo de equipo: Todos'
              : 'Tipo de equipo (${selectedTypes.length} seleccionados)',
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            FilterChip(
              label: const Text('Todos'),
              selected: selectedTypes.isEmpty,
              onSelected: busy
                  ? null
                  : (_) => setState(() => selectedTypes.clear()),
            ),
            for (final item in ((ref.watch(ticCatalogProvider).asData?.value['types']
                        as List?) ??
                    defaultEquipmentTypes))
              Builder(
                builder: (_) {
                  final map = Map<String, dynamic>.from(item as Map);
                  final val = '${map['value']}';
                  final label = '${map['label']}';
                  final active = selectedTypes.contains(val);
                  return FilterChip(
                    label: Text(label),
                    selected: active,
                    onSelected: busy
                        ? null
                        : (v) => setState(() {
                              if (v) {
                                selectedTypes.add(val);
                              } else {
                                selectedTypes.remove(val);
                              }
                            }),
                  );
                },
              ),
          ],
        ),
        const SizedBox(height: 16),
        TextField(
          controller: search,
          decoration: InputDecoration(
            labelText: 'Código, serie o responsable',
            suffixIcon: IconButton(
              tooltip: 'Leer QR o código de barras',
              icon: const Icon(Icons.qr_code_scanner),
              onPressed: () async {
                final code = await scanTicCode(context);
                if (mounted && code != null) {
                  search.text = code;
                  q = code;
                }
              },
            ),
            border: OutlineInputBorder(),
          ),
          onChanged: (v) => q = v,
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          children: [
            for (final initial in [true, false])
              OutlinedButton.icon(
                icon: const Icon(Icons.calendar_today),
                label: Text(
                  '${initial ? 'Desde' : 'Hasta'}: ${(initial ? from : to)?.toIso8601String().split('T').first ?? 'sin filtro'}',
                ),
                onPressed: busy
                    ? null
                    : () async {
                        final date = await showDatePicker(
                          context: context,
                          initialDate: DateTime.now(),
                          firstDate: DateTime(2000),
                          lastDate: DateTime(2100),
                        );
                        if (date != null) {
                          setState(() {
                            if (initial) {
                              from = date;
                            } else {
                              to = date;
                            }
                          });
                        }
                      },
              ),
            TextButton(
              onPressed: () => setState(() {
                from = null;
                to = null;
              }),
              child: const Text('Quitar fechas'),
            ),
          ],
        ),
        if (error.isNotEmpty)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(error, style: const TextStyle(color: Colors.red)),
          ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: busy ? null : share,
          icon: const Icon(Icons.picture_as_pdf),
          label: Text(busy ? 'Preparando PDF...' : 'Generar y compartir PDF'),
        ),
      ],
    ),
  );
}
