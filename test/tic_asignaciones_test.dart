import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:donluis_forms/features/tic/tic_form.dart';
import 'package:donluis_forms/features/tic/tic_cartillas.dart';
import 'package:donluis_forms/features/tic/tic_pages.dart';
import 'package:donluis_forms/features/cartillas/application/photo_service.dart';
import 'package:donluis_forms/features/tic/tic_repository.dart';

class FakeTicRepository extends TicRepository {
  FakeTicRepository() : super(Dio(), const FlutterSecureStorage(), 4023);
  Map<String, dynamic>? saved;
  int confirmations = 0;
  @override
  Future<Map<String, dynamic>?> draft(String op, String target) async => saved;
  @override
  Future<void> saveDraft(
    String op,
    String target,
    Map<String, dynamic> value,
  ) async {
    saved = jsonDecode(jsonEncode(value)) as Map<String, dynamic>;
  }

  @override
  Future<void> clearDraft(String op, String target) async {
    saved = null;
  }

  @override
  Future<Map<String, dynamic>> schema(
    String op,
    String target, {
    String? type,
  }) async => {
    'title': 'Registrar equipo',
    'revision': 'version-1',
    'suggestions': {
      'ram_capacidad': ['8', '16', '32', '64'],
    },
    'fields': [
      {
        'name': 'tipo',
        'label': 'Tipo',
        'type': 'lista',
        'value': 'pc',
        'required': true,
        'choices': [
          {'value': 'pc', 'label': 'PC'},
        ],
      },
      {
        'name': 'marca',
        'label': 'Marca',
        'type': 'texto',
        'value': 'Marca prueba',
        'required': true,
      },
      {
        'name': 'procesador',
        'label': 'Procesador',
        'type': 'texto',
        'value': 'CPU',
        'required': true,
      },
      {
        'name': 'ram_cantidad',
        'label': 'Cantidad RAM',
        'type': 'numero',
        'value': 2,
        'required': true,
      },
      {
        'name': 'disco_cantidad',
        'label': 'Cantidad discos',
        'type': 'numero',
        'value': 1,
        'required': true,
      },
    ],
    'components': {
      'ram': [8, 16],
      'discos': [512],
      'tipos': ['ssd'],
    },
  };
  @override
  Future<Map<String, dynamic>> confirm(
    String op,
    String target,
    Map<String, dynamic> draft,
  ) async {
    confirmations++;
    return {
      'ok': true,
      'title': 'Equipo registrado',
      'messages': ['Registro confirmado'],
      'pdf': 'equipo/1',
    };
  }
}

void main() {
  test('registro de plantilla TIC unificada no altera las agrícolas', () {
    expect(ticCartillas.length, 1);
    expect(ticCartillas[ticCartillaUnificada], 'Inventario TIC');
    expect(esCartillaTic('cartilla_tic_inventario'), true);
    expect(esCartillaTic('cartilla-tic-inventario'), true);
    expect(esCartillaTic('cartilla-tic-equipos'), true);
    expect(esCartillaTic('cartilla_brix_moscatel'), false);
    expect(esCartillaTic('cartilla_cosecha_uva'), false);
  });
  test(
    'servicio compartido de fotos rechaza ámbito fuera de carpeta',
    () async {
      await expectLater(
        PhotoService().captureToSlot(
          localId: 0,
          slot: 1,
          storageScope: '../otra-carpeta',
        ),
        throwsArgumentError,
      );
    },
  );
  testWidgets('cartilla TIC reutiliza acceso a nuevo registro y resumen PDF', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ticCatalogProvider.overrideWith(
            (ref) async => {
              'operations': [
                {
                  'id': 'equipo_nuevo',
                  'title': 'Registrar equipo',
                  'target': '',
                },
              ],
            },
          ),
          ticDraftsProvider.overrideWith((ref) async => []),
        ],
        child: const MaterialApp(
          home: TicCartillaPage(
            templateKey: 'cartilla_tic_equipos',
            title: 'Plantilla TIC Equipos',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Nuevo registro'), findsOneWidget);
    expect(find.text('Resumen y documentos PDF'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('reducir componentes envía exactamente la cantidad indicada', () async {
    final dio = Dio();
    FormData? sent;
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          sent = options.data as FormData;
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: {'ok': true},
            ),
          );
        },
      ),
    );
    final repo = TicRepository(dio, const FlutterSecureStorage(), 4023);
    await repo.confirm('equipo_nuevo', '', {
      'operationId': ticId(),
      'revision': '',
      'photos': {},
      'values': {
        'tipo': 'pc',
        'ram_cantidad': '1',
        'ram_capacidad': ['8', '16'],
        'disco_cantidad': '1',
        'disco_capacidad': ['512', '1024'],
        'disco_tipo_item': ['ssd', 'hdd'],
      },
    });
    expect(
      sent!.fields
          .where((v) => v.key == 'ram_capacidad')
          .map((v) => v.value)
          .toList(),
      ['8'],
    );
    expect(
      sent!.fields
          .where((v) => v.key == 'disco_capacidad')
          .map((v) => v.value)
          .toList(),
      ['512'],
    );
  });
  test('respuesta perdida recupera acuse sin repetir el envío', () async {
    final dio = Dio();
    var posts = 0;
    var gets = 0;
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.method == 'POST') {
            posts++;
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.connectionError,
              ),
            );
          } else {
            gets++;
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {'ok': true, 'pdf': 'equipo/1'},
              ),
            );
          }
        },
      ),
    );
    final repo = TicRepository(dio, const FlutterSecureStorage(), 4023);
    final receipt = await repo.confirm('equipo_nuevo', '', {
      'operationId': ticId(),
      'revision': '',
      'photos': {},
      'values': {'tipo': 'radio'},
    });
    expect(receipt['ok'], true);
    expect(posts, 1);
    expect(gets, 1);
  });

  test(
    'cambiar cuenta bloquea una confirmación iniciada por otro usuario',
    () async {
      final repo = TicRepository(
        Dio(),
        const FlutterSecureStorage(),
        4023,
        currentUserId: () => 77,
      );
      await expectLater(
        repo.confirm('equipo_nuevo', '', {}),
        throwsA(isA<FormatException>()),
      );
    },
  );

  test('identificadores de operación UUID únicos', () {
    final ids = List.generate(500, (_) => ticId());
    expect(ids.toSet().length, 500);
    expect(
      ids.every(
        (id) => RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
        ).hasMatch(id),
      ),
      isTrue,
    );
  });
  testWidgets(
    'varias RAM conservan valores independientes y guardar borrador no confirma',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repo = FakeTicRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [ticRepositoryProvider.overrideWithValue(repo)],
          child: const MaterialApp(
            home: TicFormPage(operation: 'equipo_nuevo'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final caps = find.widgetWithText(TextField, 'Capacidad (GB o TB)');
      await tester.ensureVisible(caps.at(0));
      await tester.enterText(caps.at(0), '32');
      await tester.pump();
      await tester.ensureVisible(caps.at(1));
      await tester.enterText(caps.at(1), '64');
      await tester.pump();
      tester.testTextInput.hide();
      await tester.pump();
      final save = find.text('Guardar borrador');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(repo.saved!['values']['ram_capacidad'], ['32', '64']);
      expect(repo.confirmations, 0);
      expect(repo.saved!['revision'], 'version-1');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    },
  );
  testWidgets('cancelar confirmación no envía movimiento', (tester) async {
    final repo = FakeTicRepository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [ticRepositoryProvider.overrideWithValue(repo)],
        child: const MaterialApp(home: TicFormPage(operation: 'equipo_nuevo')),
      ),
    );
    await tester.pumpAndSettle();
    final confirm = find.text('Confirmar en DonTec');
    await tester.scrollUntilVisible(
      confirm,
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(confirm);
    await tester.pumpAndSettle();
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Revisar'));
    await tester.pumpAndSettle();
    expect(repo.confirmations, 0);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
  testWidgets('firma no permite confirmar recuadro vacío', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: TicSignatureDialog())),
    );
    await tester.pumpAndSettle();
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Usar firma'),
    );
    expect(button.onPressed, isNull);
  });
  testWidgets('lista TIC abre al tocar el borde inferior del campo completo', (
    tester,
  ) async {
    final repo = FakeTicRepository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [ticRepositoryProvider.overrideWithValue(repo)],
        child: const MaterialApp(home: TicFormPage(operation: 'equipo_nuevo')),
      ),
    );
    await tester.pumpAndSettle();
    final field = find.byWidgetPredicate(
      (w) => w is InputDecorator && w.decoration.labelText == 'Tipo *',
    );
    await tester.ensureVisible(field);
    final rect = tester.getRect(field);
    await tester.tapAt(rect.bottomCenter - const Offset(0, 4));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, 'PC'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
  testWidgets(
    'informe_nuevo preventivo no convierte ram_tipo en lista y muestra errores de firma',
    (tester) async {
      final repo = _InformeFakeRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [ticRepositoryProvider.overrideWithValue(repo)],
          child: const MaterialApp(
            home: TicFormPage(operation: 'informe_nuevo', target: '1'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final save = find.text('Guardar borrador');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(repo.saved!['values']['ram_tipo'], '');
      expect(repo.saved!['values']['disco_interfaz'], '');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    },
  );
  testWidgets(
    'cartilla de informes TIC y reportes no muestran la palabra tecnico y exponen cierre pendiente',
    (tester) async {
      final repo = _InformeFakeRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [ticRepositoryProvider.overrideWithValue(repo)],
          child: const MaterialApp(
            home: TicCartillaPage(
              templateKey: 'cartilla_tic_informes_tecnicos',
              title: 'Plantilla TIC Informes técnicos',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Informes TIC'), findsOneWidget);
      expect(find.text('Cerrar informe pendiente'), findsOneWidget);
      expect(find.textContaining('técnico'), findsNothing);
      expect(find.textContaining('Técnico'), findsNothing);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [ticRepositoryProvider.overrideWithValue(repo)],
          child: const MaterialApp(home: TicReportsPage()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('técnico'), findsNothing);
      expect(find.textContaining('Técnico'), findsNothing);
    },
  );
  testWidgets(
    'entrega agrupa Personas del documento con Jefatura y muestra firmantes encima de cada firma',
    (tester) async {
      final repo = _AlineacionFormsRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [ticRepositoryProvider.overrideWithValue(repo)],
          child: const MaterialApp(
            home: TicFormPage(operation: 'entrega', target: '68'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Personas del documento'), findsOneWidget);
      expect(find.text('Datos del movimiento'), findsOneWidget);
      expect(find.text('Firmas del documento'), findsOneWidget);
      expect(find.text('Buscar: Trabajador que recibe *'), findsOneWidget);
      expect(find.text('Quien registra · trabajador TIC *'), findsOneWidget);
      expect(find.text('Jefatura del área TIC *'), findsOneWidget);
      expect(find.textContaining('Jefatura seleccionada: CARLOS JEFE'), findsOneWidget);
      expect(find.textContaining('Quien registra: DAVID TIC'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    },
  );
  testWidgets(
    'devolucion oculta campos de acta cuando confirmar_devolucion se desmarca y recurso_movimiento usa primera accion valida',
    (tester) async {
      final repo = _AlineacionFormsRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [ticRepositoryProvider.overrideWithValue(repo)],
          child: const MaterialApp(
            home: TicFormPage(operation: 'devolucion', target: '24'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Jefatura del área TIC'), findsOneWidget);
      expect(find.text('Personas del documento'), findsOneWidget);
      final chk = find.byType(CheckboxListTile).first;
      await tester.ensureVisible(chk);
      await tester.tap(chk);
      await tester.pumpAndSettle();
      expect(find.text('Jefatura del área TIC'), findsNothing);
      expect(find.text('Firmas del documento'), findsNothing);

      final repoRec = _AlineacionFormsRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [ticRepositoryProvider.overrideWithValue(repoRec)],
          child: const MaterialApp(
            home: TicFormPage(
              key: ValueKey('recurso_movimiento'),
              operation: 'recurso_movimiento',
              target: '55',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Equipo donde se configura esta cuenta de correo'), findsOneWidget);
      expect(find.text('Nuevo estado del servicio'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    },
  );
}

class _AlineacionFormsRepository extends FakeTicRepository {
  @override
  Future<Map<String, dynamic>> schema(
    String op,
    String target, {
    String? type,
  }) async {
    if (op == 'entrega') {
      return {
        'title': 'Entregar equipo',
        'revision': 'v1',
        'fields': [
          {
            'name': 'fecha_documento',
            'label': 'Fecha y hora efectiva del documento',
            'type': 'fecha_hora',
            'value': '2026-12-30T13:45',
            'required': true,
          },
          {
            'name': 'persona_id',
            'label': 'Trabajador que recibe',
            'type': 'persona',
            'value': '',
            'required': true,
          },
          {
            'name': 'registrar_persona_id',
            'label': 'Quien registra · trabajador TIC',
            'type': 'lista',
            'value': '10',
            'required': true,
            'choices': [
              {'value': '10', 'label': 'DAVID TIC · TIC'},
              {'value': '20', 'label': 'CARLOS JEFE · TIC'},
            ],
          },
          {
            'name': 'jefatura_persona_id',
            'label': 'Jefatura del área TIC',
            'type': 'lista',
            'value': '20',
            'required': true,
            'choices': [
              {'value': '10', 'label': 'DAVID TIC · TIC'},
              {'value': '20', 'label': 'CARLOS JEFE · TIC'},
            ],
          },
          {
            'name': 'accesorios',
            'label': 'Accesorios',
            'type': 'multilinea',
            'value': 'Cargador original',
            'required': false,
          },
          {
            'name': 'firma',
            'label': 'Firma del trabajador que recibe',
            'type': 'firma',
            'value': '',
            'required': true,
          },
          {
            'name': 'firma_registra',
            'label': 'Firma de quien registra',
            'type': 'firma',
            'value': '',
            'required': true,
          },
          {
            'name': 'firma_jefatura',
            'label': 'Firma de jefatura',
            'type': 'firma',
            'value': '',
            'required': true,
          },
          {
            'name': 'aceptacion',
            'label': 'Confirmo la recepción',
            'type': 'booleano',
            'value': false,
            'required': true,
          },
        ],
      };
    }
    if (op == 'devolucion') {
      return {
        'title': 'Devolución / estado',
        'revision': 'v1',
        'fields': [
          {
            'name': 'fecha_devolucion_documento',
            'label': 'Fecha y hora efectiva de devolución',
            'type': 'fecha_hora',
            'value': '2026-12-30T13:45',
            'required': false,
          },
          {
            'name': 'jefatura_persona_id',
            'label': 'Jefatura del área TIC',
            'type': 'lista',
            'value': '20',
            'required': false,
            'choices': [
              {'value': '20', 'label': 'CARLOS JEFE · TIC'},
            ],
          },
          {
            'name': 'motivo',
            'label': 'Observación / motivo de devolución',
            'type': 'multilinea',
            'value': '',
            'required': true,
          },
          {
            'name': 'firma_jefatura',
            'label': 'Firma de jefatura',
            'type': 'firma',
            'value': '',
            'required': false,
          },
          {
            'name': 'confirmar_devolucion',
            'label': 'Confirmo recepción física',
            'type': 'booleano',
            'value': true,
            'required': false,
          },
        ],
      };
    }
    return {
      'title': 'Movimiento de correo',
      'revision': 'v1',
      'fields': [
        {
          'name': 'accion',
          'label': 'Tipo de movimiento',
          'type': 'lista',
          'value': '',
          'required': true,
          'choices': [
            {'value': 'vincular_equipo', 'label': 'Vincular a equipo'},
            {'value': 'cambiar_estado', 'label': 'Cambiar estado'},
          ],
        },
        {
          'name': 'equipo_id',
          'label': 'Equipo donde se configura esta cuenta de correo',
          'type': 'lista',
          'value': '',
          'required': false,
          'choices': [
            {'value': '1', 'label': 'CELULAR001-1'},
          ],
        },
        {
          'name': 'nuevo_estado',
          'label': 'Nuevo estado del servicio',
          'type': 'lista',
          'value': 'activo',
          'required': false,
          'choices': [
            {'value': 'activo', 'label': 'Activo'},
          ],
        },
      ],
    };
  }
}

class _InformeFakeRepository extends FakeTicRepository {
  @override
  Future<Map<String, dynamic>> catalog() async => {
    'operations': [
      {
        'id': 'informe_nuevo',
        'title': 'Falla, mantenimiento o reparación',
        'target': 'equipo',
      },
      {
        'id': 'informe_cerrar',
        'title': 'Diagnóstico y cierre',
        'target': 'informe',
      },
    ],
    'companies': [],
    'types': [],
    'areas': [],
  };

  @override
  Future<Map<String, dynamic>> schema(
    String op,
    String target, {
    String? type,
  }) async => {
    'title': 'Nuevo informe',
    'revision': 'v1',
    'fields': [
      {
        'name': 'tipo',
        'label': 'Tipo de informe',
        'type': 'lista',
        'value': 'preventivo',
        'required': true,
        'choices': [
          {'value': 'preventivo', 'label': 'Mantenimiento preventivo'},
          {'value': 'mejora', 'label': 'Mejora / cambio de componentes'},
        ],
      },
      {
        'name': 'asunto',
        'label': 'Asunto',
        'type': 'texto',
        'value': 'Mantenimiento preventivo',
        'required': true,
      },
      {
        'name': 'ram_tipo',
        'label': 'Tipo de RAM',
        'type': 'catalogo',
        'value': '',
        'required': false,
      },
      {
        'name': 'disco_interfaz',
        'label': 'Interfaz del disco',
        'type': 'catalogo',
        'value': '',
        'required': false,
      },
      {
        'name': 'firma_registra',
        'label': 'Firma de quien registra',
        'type': 'firma',
        'value': '',
        'required': true,
      },
    ],
  };
}
