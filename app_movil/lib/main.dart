// ============================================================================
// Aula Remota AR-77 — App administrativa
//
// Supervisa el laboratorio y permite las acciones autorizadas por el rol de
// la sesión. Los datos siempre proceden de la API o de la Lambda de control.
// ============================================================================

import 'package:flutter/material.dart';

import 'acceso_supabase.dart';
import 'bloqueo.dart';
import 'movimiento.dart';
import 'nucleo.dart';
import 'pantallas.dart';

// Los colores, el cliente de la API y los ajustes viven en nucleo.dart para que
// bloqueo.dart y escritorio.dart puedan usarlos sin importaciones circulares.
// Se reexportan para que quien importe main.dart siga viendolo todo.
export 'nucleo.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Antes de runApp: Ajustes.cargar() restaura la sesion de Supabase y para eso
  // el SDK tiene que estar listo.
  await inicializarAcceso();
  runApp(const AulaRemotaApp());
}

// ---------------------------------------------------------------- app

class AulaRemotaApp extends StatefulWidget {
  const AulaRemotaApp({super.key});

  /// Volver de mirar una notificación no debería obligar a poner la huella
  /// otra vez: eso cansa y acaba con el usuario desactivando el bloqueo. Se
  /// vuelve a pedir solo si estuvo fuera más de este tiempo. Es variable solo
  /// para que una prueba no tenga que esperar 30 segundos reales.
  @visibleForTesting
  static Duration graciaBloqueo = const Duration(seconds: 30);
  @override
  State<AulaRemotaApp> createState() => _AulaRemotaAppState();
}

class _AulaRemotaAppState extends State<AulaRemotaApp>
    with WidgetsBindingObserver {
  /// Si la app esta tapada por la pantalla de bloqueo ahora mismo.
  bool _bloqueada = false;

  /// Para poder vaciar la pila de pantallas al bloquear (ver [_bloquear]).
  final _navegador = GlobalKey<NavigatorState>();

  /// Cuando se fue a segundo plano. Nulo si esta en primer plano.
  DateTime? _desdeFondo;

  /// Explica en Acceso por qué se cerró una sesión sin revelar datos técnicos.
  String? _motivoAcceso;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ajustes.addListener(_alCambiarAjustes);
    ajustes.cargar().then((_) {
      if (mounted &&
          ajustes.configurado &&
          !ajustes.sesionCaducada &&
          ajustes.bloqueoActivo) {
        _bloquear();
      }
    });
  }

  /// Tapa la app con el bloqueo.
  ///
  /// Cambiar `home` NO basta: la pantalla de bloqueo ocupa la ruta raíz, y
  /// Cuenta, Escritorio o un diálogo abiertos son rutas ENCIMA de ella. Sin
  /// vaciar la pila, volver tras 30 s dejaba a la vista la pantalla que
  /// estuviera abierta (incluido el escritorio remoto de un alumno) y el PIN
  /// solo aparecía al darle atrás. Un bloqueo que deja ver y tocar lo de
  /// debajo es decorativo.
  void _bloquear() {
    _navegador.currentState?.popUntil((r) => r.isFirst);
    setState(() => _bloqueada = true);
  }

  void _alCambiarAjustes() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ajustes.removeListener(_alCambiarAjustes);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState estado) {
    if (!ajustes.bloqueoActivo) return;

    // "inactive" tambien cubre el momento en que aparece el dialogo del sistema
    // para la huella. Si se contara como irse al fondo, la propia peticion
    // biometrica dispararia otro bloqueo: un bucle del que no se sale.
    if (estado == AppLifecycleState.paused) {
      _desdeFondo = DateTime.now();
    } else if (estado == AppLifecycleState.resumed) {
      final fuera = _desdeFondo;
      _desdeFondo = null;
      if (fuera != null &&
          DateTime.now().difference(fuera) > AulaRemotaApp.graciaBloqueo) {
        _bloquear();
      }
    }
  }

  ThemeData _tema(bool oscuro) => temaAulaRemota(oscuro);

  @override
  Widget build(BuildContext context) {
    // El cambio claro/oscuro se funde con la curva de la app; con "Quitar
    // animaciones" salta. Aquí no hay MediaQuery todavía (esta es la raíz),
    // así que se pregunta directamente a la plataforma.
    final sinAnimaciones = View.of(
      context,
    ).platformDispatcher.accessibilityFeatures.disableAnimations;
    return MaterialApp(
      navigatorKey: _navegador,
      title: 'Aula Remota',
      debugShowCheckedModeBanner: false,
      themeAnimationDuration: sinAnimaciones ? Duration.zero : Mov.barraColor,
      themeAnimationCurve: curvaAr,
      theme: _tema(ajustes.oscuro),
      home: _inicio(),
    );
  }

  Widget _inicio() {
    if (!ajustes.cargado) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (!ajustes.bienvenidaVista) {
      return PantallaBienvenida(onContinuar: ajustes.marcarBienvenida);
    }
    if (!ajustes.configurado) {
      return PantallaAcceso(
        key: ValueKey(_motivoAcceso ?? ajustes.avisoAcceso),
        // El motivo que da el panel al caducar gana; si la sesion se cerro sola
        // (renovacion fallida, cuenta deshabilitada) lo explica Ajustes.
        mensajeInicial: _motivoAcceso ?? ajustes.avisoAcceso,
        onEntrar: (sesion, mantener) async {
          await ajustes.guardarSesion(
            token: sesion.token,
            usuario: sesion.usuario,
            rol: sesion.rol,
            mantener: mantener,
            venceEn: sesion.venceEn,
            origen: sesion.origen,
            permisos: sesion.permisos,
          );
          if (!mounted) return;
          setState(() {
            _motivoAcceso = null;
            _bloqueada = ajustes.bloqueoActivo;
          });
        },
      );
    }
    if (_bloqueada) {
      return PantallaBloqueo(
        onEntrar: () => setState(() => _bloqueada = false),
      );
    }
    return PanelNuevo(
      onSesionCaducada: (motivo) async {
        // Caducar no es cerrar: el control del servidor se conserva (ver
        // Ajustes.caducarSesion). El cierre manual ya se llevó todo antes.
        await ajustes.caducarSesion();
        if (!mounted) return;
        setState(() {
          _bloqueada = false;
          _motivoAcceso = motivo;
        });
      },
    );
  }
}

/// Tema de la app, en una funcion de nivel superior y no dentro del State.
///
/// La vista previa necesita exactamente este tema. Mientras vivia dentro del
/// State no podia alcanzarlo y lo reconstruia a mano, con lo que la vista
/// previa MENTIA: mostraba la barra de navegacion lila de Material 3 que la
/// app real ya no tiene. Un entorno de revision que no usa el tema de
/// produccion no sirve para revisar nada.
ThemeData temaAulaRemota(bool oscuro) {
  final base = oscuro ? ThemeData.dark() : ThemeData.light();
  final t = oscuro ? Tono.oscuro : Tono.claro;
  final superficie = oscuro ? C.dSurface : C.surface;

  return base.copyWith(
    // Sin onda de tinta de Material: el prototipo no la tiene, tiene el
    // hundido de [Hundible] (movimiento.dart). Dos respuestas a la vez
    // serían ruido.
    splashFactory: NoSplash.splashFactory,
    scaffoldBackgroundColor: oscuro ? C.dBg : C.bg,
    colorScheme: base.colorScheme.copyWith(
      primary: t.brand,
      secondaryContainer: t.surface2,
      onSecondaryContainer: t.ink,
      surface: superficie,
    ),
    extensions: [t],
    textTheme: base.textTheme.apply(
      bodyColor: oscuro ? C.dText : C.text,
      displayColor: oscuro ? C.dText : C.text,
    ),

    // SIN navigationBarTheme: la barra de secciones es un widget propio
    // (_BarraSecciones), no el NavigationBar de Material. Aqui vivia un
    // bloque para apagar el lila que Material 3 le mete a NavigationBar por
    // surfaceContainer y secondaryContainer; ya no hay ningun NavigationBar
    // en la app, asi que ese bloque solo configuraba algo inexistente. Si
    // alguna vez vuelve uno, el problema del lila vuelve con el.
    appBarTheme: AppBarTheme(
      backgroundColor: superficie,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      foregroundColor: oscuro ? C.dText : C.text,
      // `.cab h1` del prototipo: 21 px, peso 500. Sin esto, cada pantalla
      // heredaba los 22 px de Material y Cuenta, además, sin el peso 500.
      titleTextStyle: TextStyle(
        fontSize: 21,
        fontWeight: FontWeight.w500,
        letterSpacing: -0.42,
        color: oscuro ? C.dText : C.text,
      ),
    ),

    dividerTheme: DividerThemeData(color: t.line, thickness: 1, space: 1),

    // Todo lo que sigue es lo que Material 3 trae por defecto y el sistema de
    // diseño NO usa: lila (secondaryContainer), rectángulos de 8 px, morado
    // en los interruptores. Se corrige aquí, una vez, para que un widget de
    // Material nuevo nazca ya con el aspecto del prototipo y no haya que
    // acordarse de estilarlo caso por caso.
    chipTheme: ChipThemeData(
      backgroundColor: superficie,
      selectedColor: t.ink,
      showCheckmark: false,
      side: BorderSide.none,
      shape: const StadiumBorder(),
      labelStyle: TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w500,
        color: t.text2,
      ),
      secondaryLabelStyle: TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w500,
        color: t.sobreInk,
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: const WidgetStatePropertyAll(StadiumBorder()),
        side: const WidgetStatePropertyAll(BorderSide.none),
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? t.ink : superficie,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? t.sobreInk : t.text2,
        ),
      ),
    ),
    // 46×28 con perilla de 22 en el prototipo; Material 3 fija 52×32 y no lo
    // deja cambiar desde el tema, así que aquí solo van los colores.
    switchTheme: SwitchThemeData(
      thumbColor: const WidgetStatePropertyAll(Colors.white),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? t.brand : t.line,
      ),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      thumbIcon: const WidgetStatePropertyAll(Icon(null)),
    ),
    checkboxTheme: CheckboxThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
      fillColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? t.brand : t.surface2,
      ),
      checkColor: WidgetStatePropertyAll(oscuro ? C.dSobreBrand : C.sobreBrand),
      side: WidgetStateBorderSide.resolveWith(
        (s) => BorderSide(
          width: 1.5,
          color: s.contains(WidgetState.selected) ? t.brand : t.line,
        ),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: superficie,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      // `.hoja`: título de 17 y texto de 13,5 en gris, igual que la hoja de
      // "Si no puedes entrar".
      titleTextStyle: TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w500,
        letterSpacing: -0.34,
        color: t.ink,
      ),
      contentTextStyle: TextStyle(fontSize: 13.5, height: 1.5, color: t.text2),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: superficie,
      contentTextStyle: TextStyle(fontSize: 14, color: t.ink),
      actionTextColor: t.brand,
      elevation: 3,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
    ),
  );
}
