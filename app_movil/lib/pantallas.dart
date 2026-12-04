import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'acceso_supabase.dart';
import 'bloqueo.dart';
import 'colores_acceso.dart';
import 'escritorio.dart';
import 'modelos.dart';
import 'movimiento.dart';
import 'nucleo.dart';

typedef AlEntrar = Future<void> Function(SesionUsuario sesion, bool mantener);

const _radioTarjeta = 22.0;
const _margen = 16.0;

Color _fondo(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark ? C.dBg : C.bg;

Color _superficie(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark ? C.dSurface : C.surface;

Color _portada(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark ? C.dSurface2 : C.text;

/// Iconos CLAROS en la barra de estado: la curva de arriba pasa por detrás y
/// es oscura en los dos temas. Android lee `statusBarIconBrightness` e iOS
/// `statusBarBrightness`, y van al revés. Se aplica con `AnnotatedRegion` y no
/// con `SystemChrome` para que el resto de la app recupere lo suyo al salir.
const _barrasSobreCurva = SystemUiOverlayStyle(
  statusBarIconBrightness: Brightness.light,
  statusBarBrightness: Brightness.dark,
);

/// Curva de abajo: el azul de marca en claro. En oscuro NO el cian
/// (`C.dBrand`): como mancha grande resulta chillón. El `0xFF0B4F63` es el
/// color de la portada oscura de la versión anterior de esta pantalla.
Color _curvaAbajo(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? const Color(0xFF0B4F63)
    : C.brand;

class PantallaBienvenida extends StatelessWidget {
  final Future<void> Function() onContinuar;
  const PantallaBienvenida({super.key, required this.onContinuar});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<Tono>()!;
    final oscuro = Theme.of(context).brightness == Brightness.dark;
    final barras = MediaQuery.paddingOf(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: _barrasSobreCurva,
      child: Scaffold(
        backgroundColor: _fondo(context),
        // Sin `SafeArea`: las curvas sangran hasta el borde y los márgenes del
        // sistema se suman solo al contenido (arriba y abajo).
        // Con texto grande o en pantallas bajas el cuerpo se desplaza; si
        // sobra sitio, "Continuar" y el pie se apoyan abajo (`.auth`).
        body: CustomScrollView(
          slivers: [
            SliverFillRemaining(
              hasScrollBody: false,
              child: _FondoCurvas(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const _PortadaAcceso(subtitulo: 'AR-77 · UTEQ'),
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          _margen + 4,
                          40,
                          _margen + 4,
                          24 + barras.bottom,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Supervisión\ndel laboratorio',
                              style: TextStyle(
                                fontSize: 27,
                                fontWeight: FontWeight.w500,
                                letterSpacing: -0.81,
                                height: 1.15,
                              ),
                            ),
                            const SizedBox(height: 9),
                            Text(
                              'Mira cómo va el servidor, quién está dentro y qué '
                              'necesita atención, desde el teléfono.',
                              style: TextStyle(
                                fontSize: 14,
                                height: 1.55,
                                color: t.text2,
                              ),
                            ),
                            const Spacer(),
                            const SizedBox(height: 18),
                            // El texto y el círculo son un solo control: el
                            // área táctil es una sola.
                            Semantics(
                              button: true,
                              label: 'Continuar',
                              excludeSemantics: true,
                              child: InkWell(
                                key: const Key('bienvenida-continuar'),
                                onTap: onContinuar,
                                borderRadius: BorderRadius.circular(999),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  children: [
                                    const Text(
                                      'Continuar',
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                    const SizedBox(width: 14),
                                    Hundible(
                                      escala: 0.93,
                                      duracion: Mov.pulsacionCirculo,
                                      child: Container(
                                        width: 54,
                                        height: 54,
                                        decoration: BoxDecoration(
                                          color: t.brand,
                                          shape: BoxShape.circle,
                                          // El círculo cae sobre la mancha de
                                          // abajo, del mismo azul: el aro del
                                          // color del fondo lo recorta.
                                          border: Border.all(
                                            color: _fondo(context),
                                            width: 3,
                                          ),
                                        ),
                                        child: Icon(
                                          Icons.arrow_forward,
                                          size: 22,
                                          color: oscuro
                                              ? C.dSobreBrand
                                              : C.sobreBrand,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 20),
                            Center(
                              child: Text(
                                'Aula Remota · AR-77',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: oscuro ? C.dText3 : C.textFondo,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class PantallaAcceso extends StatefulWidget {
  final AlEntrar onEntrar;
  final Api? api;

  /// El acceso con Supabase. Nulo = el global ([servicioAcceso]); se inyecta
  /// para probar sin red ni SDK.
  final ServicioAcceso? acceso;
  final String? mensajeInicial;
  const PantallaAcceso({
    super.key,
    required this.onEntrar,
    this.api,
    this.acceso,
    this.mensajeInicial,
  });

  @override
  State<PantallaAcceso> createState() => _PantallaAccesoState();
}

class _PantallaAccesoState extends State<PantallaAcceso> {
  late final TextEditingController _servidor;
  final _usuario = TextEditingController();
  final _contrasena = TextEditingController();
  final _usuarioFoco = FocusNode();
  final _contrasenaFoco = FocusNode();
  String? _errorServidor;
  String? _errorUsuario;
  String? _errorContrasena;
  ApiError? _error;
  bool _ocultar = true;
  bool _mantener = true;
  bool _enviando = false;

  @override
  void initState() {
    super.initState();
    _servidor = TextEditingController(text: ajustes.servidor);
  }

  /// Solo el login de la API puede decir "no contesta" (maestro y alumno): el
  /// de Supabase no depende de la máquina. Una contraseña incorrecta sí recibe
  /// respuesta (401) y nunca es esto.
  bool get _noResponde => _error?.servidorNoResponde == true;

  @override
  void dispose() {
    _servidor.dispose();
    _usuario.dispose();
    _contrasena.dispose();
    _usuarioFoco.dispose();
    _contrasenaFoco.dispose();
    super.dispose();
  }

  Future<void> _entrar() async {
    final servidor = _servidor.text.trim();
    final usuario = _usuario.text.trim();
    final contrasena = _contrasena.text;
    setState(() {
      _errorServidor = servidor.isEmpty
          ? 'Escribe la dirección del servidor.'
          : null;
      _errorUsuario = usuario.isEmpty ? 'Escribe tu usuario.' : null;
      _errorContrasena = contrasena.isEmpty ? 'Escribe tu contraseña.' : null;
      _error = null;
    });
    if (_errorServidor != null ||
        _errorUsuario != null ||
        _errorContrasena != null) {
      (_errorServidor != null
              ? _usuarioFoco
              : _errorUsuario != null
              ? _usuarioFoco
              : _contrasenaFoco)
          .requestFocus();
      return;
    }
    setState(() => _enviando = true);
    try {
      await ajustes.guardar(s: servidor);
      final sesion = await _autenticar(servidor, usuario, contrasena);
      if (!mounted) return;
      await widget.onEntrar(sesion, _mantener);
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(
        () => _error = e.codigo == 401
            ? ApiError('Usuario o contraseña incorrectos.', null, 401)
            : e,
      );
    } finally {
      if (mounted) setState(() => _enviando = false);
    }
  }

  /// Quién autentica a quién.
  ///
  /// Un usuario que resuelve a un correo del dominio configurado se prueba
  /// primero contra Supabase, y es el ÚNICO camino que da rol admin. Pero
  /// maestros y alumnos teclean un usuario del portal ("maestro1"), que
  /// también resuelve a ese dominio, y no existen en Supabase: si Supabase
  /// dice "credenciales" (o no está disponible en esta instalación) se prueba
  /// el login de la API, que ya nunca devuelve admin. Cualquier otra causa
  /// (cuenta deshabilitada, sin rol, Supabase caído, sin internet) se dice tal
  /// cual y NO se reintenta por la otra puerta.
  Future<SesionUsuario> _autenticar(
    String servidor,
    String usuario,
    String contrasena,
  ) async {
    final api = widget.api ?? Api(servidor, '');
    final correo = correoDesdeUsuario(usuario);
    if (!esCorreoDelDominio(correo)) {
      return api.iniciarSesion(usuario, contrasena);
    }
    final acceso = widget.acceso ?? servicioAcceso;
    ErrorAcceso fallo = const ErrorAcceso(MotivoAcceso.noDisponible);
    if (acceso != null) {
      try {
        return await acceso.iniciar(correo, contrasena, mantener: _mantener);
      } on ErrorAcceso catch (e) {
        if (e.motivo != MotivoAcceso.credenciales &&
            e.motivo != MotivoAcceso.noDisponible) {
          throw e.aApiError();
        }
        fallo = e;
      }
    }
    try {
      return await api.iniciarSesion(
        correo.contains('@') ? correo.split('@').first : correo,
        contrasena,
      );
    } on ApiError catch (e) {
      // Supabase SÍ contestó que las credenciales no valen; si el portal no
      // contesta, no se le cambia la causa a "servidor sin respuesta".
      if (fallo.motivo == MotivoAcceso.credenciales) {
        if (e.codigo == 401) throw fallo.aApiError();
        if (e.servidorNoResponde) {
          // No se puede saber a cuál de las dos puertas iba la persona: un
          // administrador con la contraseña mal, o un maestro con el
          // servidor apagado. Se dicen las dos cosas, sin afirmar ninguna.
          throw ApiError(
            'No se pudo iniciar sesión',
            'Si entras como administrador, revisa tu contraseña. Si eres maestro o alumno, el servidor no contesta ahora: puede estar apagado o ser un problema de tu conexión.',
          );
        }
      }
      rethrow;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = ColoresAcceso.de(context);
    final barras = MediaQuery.paddingOf(context);
    final inicial = widget.mensajeInicial?.trim();
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: c.barras,
      child: Scaffold(
        backgroundColor: c.fondo,
        // Sin `SafeArea`: las olas sangran hasta el borde físico y los
        // márgenes del sistema se suman solo al contenido (arriba y abajo).
        // `SliverFillRemaining(hasScrollBody: false)` y no un `Column` suelto:
        // sin teclado la columna ocupa todo el alto y el `Spacer` baja el
        // botón al pulgar; con teclado o texto grande el contenido crece y la
        // pantalla se desplaza. Un `Column` con `Spacer` desbordaría ahí.
        body: CustomScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            SliverFillRemaining(
              hasScrollBody: false,
              child: _FondoOlas(
                colores: c,
                child: Padding(
                  // La ola, anclada a la barra de estado, baja hasta t + 224
                  // por la izquierda; el título arranca 16 px por debajo, en
                  // t + 240. En la maqueta el 208 era el relleno de un cuerpo
                  // que empezaba tras la barra de 32: la coordenada absoluta
                  // es 240.
                  padding: EdgeInsets.fromLTRB(
                    28,
                    barras.top + 240,
                    28,
                    36 + barras.bottom,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Inicia sesión',
                        style: TextStyle(
                          fontSize: 34,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.34,
                          height: 1.15,
                          color: c.texto,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Usa el mismo usuario con el que abres tu escritorio.',
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.5,
                          color: c.texto2,
                        ),
                      ),
                      if (inicial?.isNotEmpty == true) ...[
                        const SizedBox(height: 16),
                        _MensajeInfo(texto: inicial!),
                      ],
                      const SizedBox(height: 32),
                      if (ajustes.servidor.isEmpty) ...[
                        _CampoAccesoCaja(
                          colores: c,
                          claveCampo: const Key('campo-servidor'),
                          claveCaja: const Key('caja-servidor'),
                          controller: _servidor,
                          label: 'Servidor',
                          icon: Icons.public,
                          error: _errorServidor,
                          keyboardType: TextInputType.url,
                          textInputAction: TextInputAction.next,
                          onChanged: (_) =>
                              setState(() => _errorServidor = null),
                        ),
                        const SizedBox(height: 16),
                      ],
                      _CampoAccesoCaja(
                        colores: c,
                        claveCampo: const Key('campo-usuario'),
                        claveCaja: const Key('caja-usuario'),
                        controller: _usuario,
                        focusNode: _usuarioFoco,
                        label: 'Usuario',
                        icon: Icons.person_outline,
                        error: _errorUsuario,
                        autofillHints: const [AutofillHints.username],
                        textInputAction: TextInputAction.next,
                        onSubmitted: (_) => _contrasenaFoco.requestFocus(),
                        onChanged: (_) => setState(() => _errorUsuario = null),
                      ),
                      const SizedBox(height: 16),
                      _CampoAccesoCaja(
                        colores: c,
                        claveCampo: const Key('campo-contrasena'),
                        claveCaja: const Key('caja-contrasena'),
                        controller: _contrasena,
                        focusNode: _contrasenaFoco,
                        label: 'Contraseña',
                        icon: Icons.lock_outline,
                        error: _errorContrasena,
                        obscureText: _ocultar,
                        autofillHints: const [AutofillHints.password],
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _entrar(),
                        onChanged: (_) =>
                            setState(() => _errorContrasena = null),
                        suffix: IconButton(
                          tooltip: _ocultar
                              ? 'Mostrar la contraseña'
                              : 'Ocultar la contraseña',
                          onPressed: () => setState(() => _ocultar = !_ocultar),
                          // Se dibuja de 18 y se toca a 44.
                          constraints: const BoxConstraints(
                            minWidth: 44,
                            minHeight: 44,
                          ),
                          padding: EdgeInsets.zero,
                          iconSize: 18,
                          color: c.texto2,
                          icon: Icon(
                            _ocultar
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                        ),
                      ),
                      if (_error != null)
                        _AvisoAcceso(colores: c, error: _error!),
                      if (_noResponde) ...[
                        const SizedBox(height: 16),
                        // No afirma la causa: "no contesta" puede ser un servidor
                        // apagado o una red caída. El administrador no pasa por
                        // aquí: entra por Supabase y enciende desde el panel.
                        const _MensajeInfo(
                          texto:
                              'Si el servidor está apagado, pídele al administrador del laboratorio que lo encienda. También puede ser un problema de tu conexión.',
                        ),
                      ],
                      // 14 y no 24: la fila mide 44 por el área de toque y la
                      // casilla, de 24, queda centrada con 10 de aire arriba.
                      const SizedBox(height: 14),
                      Semantics(
                        container: true,
                        checked: _mantener,
                        label: 'Mantener la sesión abierta',
                        onTap: () => setState(() => _mantener = !_mantener),
                        child: ExcludeSemantics(
                          child: InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: () => setState(() => _mantener = !_mantener),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 44),
                              child: Row(
                                children: [
                                  _CasillaAcceso(
                                    colores: c,
                                    marcada: _mantener,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      'Mantener la sesión abierta',
                                      style: TextStyle(
                                        fontSize: 14,
                                        color: c.texto,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          onPressed: _ayuda,
                          style: TextButton.styleFrom(
                            minimumSize: const Size(44, 44),
                            // El relleno de abajo sube el texto: así queda a
                            // ~20 de la casilla aunque el área de toque mida 44.
                            padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
                            foregroundColor: c.enlace,
                            textStyle: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                            ),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: const Text('¿No puedes entrar?'),
                        ),
                      ),
                      const Spacer(),
                      const SizedBox(height: 12),
                      // Solo, abajo a la derecha. Sin la palabra «Entrar» a la
                      // vista, el nombre lo da la semántica. Se excluye la del
                      // botón y se repite `onTap`: con la etiqueta suelta
                      // quedaban dos nodos y el que lleva el nombre no podía
                      // activarse.
                      Align(
                        alignment: Alignment.centerRight,
                        child: Semantics(
                          button: true,
                          enabled: !_enviando,
                          label: 'Entrar',
                          excludeSemantics: true,
                          onTap: _enviando ? null : _entrar,
                          child: Hundible(
                            escala: 0.93,
                            duracion: Mov.pulsacionCirculo,
                            activo: !_enviando,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                boxShadow: [
                                  BoxShadow(
                                    color: c.sombraBoton,
                                    offset: const Offset(0, 8),
                                    blurRadius: 24,
                                  ),
                                ],
                              ),
                              child: IconButton.filled(
                                key: const Key('boton-entrar'),
                                tooltip: 'Entrar',
                                onPressed: _enviando ? null : _entrar,
                                style: IconButton.styleFrom(
                                  backgroundColor: c.accion,
                                  foregroundColor: c.sobreAccion,
                                  disabledBackgroundColor: c.accion,
                                  disabledForegroundColor: c.sobreAccion,
                                  fixedSize: const Size.square(64),
                                  minimumSize: const Size.square(64),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                icon: _enviando
                                    ? SizedBox.square(
                                        dimension: 22,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: c.sobreAccion,
                                        ),
                                      )
                                    : _TrazoFino(
                                        tamano: 24,
                                        color: c.sobreAccion,
                                        lineas: _TrazoFino.flecha,
                                      ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _ayuda() => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Si no puedes entrar',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w500,
                letterSpacing: -0.34,
              ),
            ),
            const SizedBox(height: 7),
            Text(
              'Pide al administrador del laboratorio que cambie tu contraseña del portal.',
              style: TextStyle(
                fontSize: 13.5,
                height: 1.5,
                color: Theme.of(ctx).extension<Tono>()!.text2,
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: Hundible(
                child: FilledButton(
                  onPressed: () => Navigator.pop(ctx),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                    shape: const StadiumBorder(),
                    textStyle: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  child: const Text('Entendido'),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Fondo común de la bienvenida y el acceso: una masa que entra por arriba
/// (donde va la marca) y otra en la esquina inferior opuesta, con el centro
/// despejado. Va dentro del sliver que se desplaza, así las curvas siguen al
/// contenido y la de abajo no se queda a medio camino con texto grande.
class _FondoCurvas extends StatelessWidget {
  final Widget child;
  const _FondoCurvas({required this.child});

  @override
  Widget build(BuildContext context) {
    final barras = MediaQuery.paddingOf(context);
    return Stack(
      // `passthrough`: el hijo recibe las mismas restricciones que el sliver,
      // para que su `Expanded` siga empujando el botón al fondo.
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          child: ExcludeSemantics(
            child: CustomPaint(
              painter: _CurvasPainter(
                arriba: _portada(context),
                abajo: _curvaAbajo(context),
                barraArriba: barras.top,
                barraAbajo: barras.bottom,
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

/// Marca del encabezado: cuadrado blanco con el icono, nombre y subtítulo, en
/// blanco porque van sobre la masa oscura de [_CurvasPainter].
class _PortadaAcceso extends StatelessWidget {
  final String subtitulo;
  const _PortadaAcceso({required this.subtitulo});

  @override
  Widget build(BuildContext context) {
    final color = _portada(context);
    return Padding(
      // 120 de alto más la barra de estado: la curva de arriba, que baja lo
      // mismo, nunca sube de ~100 bajo la marca.
      padding: EdgeInsets.fromLTRB(
        20,
        20 + MediaQuery.paddingOf(context).top,
        20,
        56,
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(Icons.desktop_windows_outlined, size: 22, color: color),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Aula Remota',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.26,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  subtitulo,
                  style: const TextStyle(color: Colors.white, fontSize: 12.5),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Las dos formas orgánicas: una cae desde arriba y se curva hacia la
/// izquierda; la otra sube por la esquina inferior derecha, lejos de la
/// casilla y el enlace, que van a la izquierda sobre el fondo liso. Su borde
/// es casi vertical a la altura del botón: el círculo queda dentro y el texto
/// que lo acompaña, fuera. Son
/// Béziers cúbicas, no arcos, para que no parezcan un círculo recortado.
class _CurvasPainter extends CustomPainter {
  final Color arriba;
  final Color abajo;

  /// Alto de las barras del sistema: las masas sangran por detrás de ellas,
  /// pero sus formas se desplazan para dejar el contenido en el mismo sitio
  /// relativo a la zona segura.
  final double barraArriba;
  final double barraAbajo;
  const _CurvasPainter({
    required this.arriba,
    required this.abajo,
    this.barraArriba = 0,
    this.barraAbajo = 0,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final t = barraArriba;
    final hb = h - barraAbajo;
    final masaArriba = Path()
      ..lineTo(w, 0)
      ..lineTo(w, t + 104)
      ..cubicTo(w * 0.80, t + 150, w * 0.58, t + 148, w * 0.44, t + 120)
      ..cubicTo(w * 0.30, t + 92, w * 0.10, t + 94, 0, t + 150)
      ..close();
    final masaAbajo = Path()
      ..moveTo(w, hb - 176)
      ..cubicTo(w * 0.90, hb - 160, w * 0.80, hb - 120, w * 0.80, hb - 86)
      ..cubicTo(w * 0.80, hb - 52, w * 0.78, hb - 20, w * 0.68, h)
      ..lineTo(w, h)
      ..close();
    canvas.drawPath(masaArriba, Paint()..color = arriba);
    canvas.drawPath(masaAbajo, Paint()..color = abajo);
  }

  @override
  bool shouldRepaint(_CurvasPainter oldDelegate) =>
      oldDelegate.arriba != arriba ||
      oldDelegate.abajo != abajo ||
      oldDelegate.barraArriba != barraArriba ||
      oldDelegate.barraAbajo != barraAbajo;
}

/// Campo de texto con la etiqueta ENCIMA, fuera de la caja (12 px, gris, 6 px
/// de separación), así que al escribir el nombre del campo sigue visible. Mide
/// 50 de alto, radio 14, fondo `surface-2` y borde de 1 px; el icono, de 18, va
/// a la izquierda.
///
/// Ya solo lo usa Cuenta. Acceso tiene el suyo ([_CampoAccesoCaja]) porque la
/// maqueta pone la etiqueta dentro de la caja.
class _CampoAcceso extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final IconData icon;
  final TextInputType? keyboardType;

  const _CampoAcceso({
    required this.controller,
    required this.label,
    required this.icon,
    this.keyboardType,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<Tono>()!;
    InputBorder borde(Color color) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: color),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: Text(label, style: TextStyle(fontSize: 12, color: t.text2)),
          ),
          const SizedBox(height: 6),
          MergeSemantics(
            child: Semantics(
              label: label,
              child: TextField(
                controller: controller,
                keyboardType: keyboardType,
                autocorrect: false,
                enableSuggestions: false,
                textCapitalization: TextCapitalization.none,
                style: const TextStyle(fontSize: 15, height: 1.3),
                decoration: InputDecoration(
                  isDense: true,
                  filled: true,
                  // Al enfocar, el campo sube a la superficie y el borde a
                  // azul de marca, como el prototipo.
                  fillColor: WidgetStateColor.resolveWith(
                    (s) => s.contains(WidgetState.focused)
                        ? _superficie(context)
                        : t.surface2,
                  ),
                  constraints: const BoxConstraints(minHeight: 50),
                  contentPadding: const EdgeInsets.fromLTRB(
                    0,
                    15.25,
                    15,
                    15.25,
                  ),
                  prefixIcon: Padding(
                    padding: const EdgeInsets.only(left: 14, right: 10),
                    child: Icon(icon, size: 18, color: t.text3),
                  ),
                  prefixIconConstraints: const BoxConstraints(
                    minWidth: 42,
                    minHeight: 18,
                  ),
                  border: borde(t.line),
                  enabledBorder: borde(t.line),
                  focusedBorder: borde(t.brand),
                  errorBorder: borde(t.crit),
                  focusedErrorBorder: borde(t.crit),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Fondo de Acceso: la ola de arriba y la de abajo de la maqueta. Aparte de
/// [_FondoCurvas] porque Bienvenida sigue con sus curvas y no debe moverse.
class _FondoOlas extends StatelessWidget {
  final ColoresAcceso colores;
  final Widget child;
  const _FondoOlas({required this.colores, required this.child});

  @override
  Widget build(BuildContext context) {
    final barras = MediaQuery.paddingOf(context);
    return Stack(
      // `passthrough`: el hijo recibe las mismas restricciones que el sliver,
      // para que su `Spacer` siga empujando el botón al fondo.
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          child: ExcludeSemantics(
            child: CustomPaint(
              painter: _OlasAccesoPainter(
                colores: colores,
                barraArriba: barras.top,
                barraAbajo: barras.bottom,
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

/// Las tres formas de la maqueta (`maqueta-login.html`, viewBox 360x800), en
/// Bézier cúbica. Las coordenadas de la maqueta se pasan al lienzo real con
/// tres funciones, para que el mapeo se pueda auditar punto por punto.
class _OlasAccesoPainter extends CustomPainter {
  final ColoresAcceso colores;

  /// Insets del sistema: las formas sangran hasta el borde físico (`0` y `h`)
  /// pero sus curvas se anclan a la zona segura, así que el color llega al
  /// borde y el contenido no.
  final double barraArriba;
  final double barraAbajo;
  const _OlasAccesoPainter({
    required this.colores,
    this.barraArriba = 0,
    this.barraAbajo = 0,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final t = barraArriba;
    final hb = h - barraAbajo;
    double mx(double x) => x * w / 360; // x proporcional al ancho
    double arribaY(double y) => t + y; // anclado a la barra de estado
    double abajoY(double y) =>
        hb - (800 - y); // anclado al borde inferior seguro

    final arriba = Path()
      ..moveTo(0, 0)
      ..lineTo(w, 0)
      ..lineTo(w, arribaY(128))
      ..cubicTo(
        mx(300),
        arribaY(150),
        mx(268),
        arribaY(206),
        mx(206),
        arribaY(214),
      )
      ..cubicTo(
        mx(150),
        arribaY(221),
        mx(110),
        arribaY(186),
        mx(56),
        arribaY(196),
      )
      ..cubicTo(mx(34), arribaY(200), mx(16), arribaY(210), 0, arribaY(224))
      ..close();
    // El filo va primero y el cuerpo encima, 16 px más abajo: queda como una
    // espuma que engorda en el valle.
    final filo = Path()
      ..moveTo(w, h)
      ..lineTo(0, h)
      ..lineTo(0, abajoY(688))
      ..cubicTo(mx(40), abajoY(698), mx(74), abajoY(722), mx(104), abajoY(738))
      ..cubicTo(
        mx(138),
        abajoY(756),
        mx(174),
        abajoY(746),
        mx(204),
        abajoY(706),
      )
      ..cubicTo(mx(240), abajoY(658), mx(294), abajoY(616), w, abajoY(588))
      ..close();
    final cuerpo = Path()
      ..moveTo(w, h)
      ..lineTo(0, h)
      ..lineTo(0, abajoY(704))
      ..cubicTo(mx(40), abajoY(714), mx(74), abajoY(738), mx(104), abajoY(754))
      ..cubicTo(
        mx(138),
        abajoY(772),
        mx(174),
        abajoY(762),
        mx(204),
        abajoY(722),
      )
      ..cubicTo(mx(240), abajoY(674), mx(294), abajoY(632), w, abajoY(604))
      ..close();

    final pintaArriba = Paint();
    if (colores.olaArribaDe == colores.olaArribaA) {
      pintaArriba.color = colores.olaArribaDe;
    } else {
      // Como el degradado del SVG: de una esquina de la caja de la forma a la
      // contraria.
      pintaArriba.shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [colores.olaArribaDe, colores.olaArribaA],
      ).createShader(arriba.getBounds());
    }
    canvas.drawPath(arriba, pintaArriba);
    canvas.drawPath(filo, Paint()..color = colores.filo);
    canvas.drawPath(cuerpo, Paint()..color = colores.cuerpo);
  }

  @override
  bool shouldRepaint(_OlasAccesoPainter oldDelegate) =>
      oldDelegate.colores != colores ||
      oldDelegate.barraArriba != barraArriba ||
      oldDelegate.barraAbajo != barraAbajo;
}

/// Icono de trazo fino dibujado sobre la rejilla de 24 de la maqueta. El
/// grosor (1,5) escala con el icono, igual que en el SVG: a 16 el palomito
/// queda más fino que la flecha de 24.
class _TrazoFino extends StatelessWidget {
  final double tamano;
  final Color color;
  final List<List<Offset>> lineas;
  const _TrazoFino({
    required this.tamano,
    required this.color,
    required this.lineas,
  });

  static const flecha = [
    [Offset(4, 12), Offset(19, 12)],
    [Offset(13, 6), Offset(19, 12), Offset(13, 18)],
  ];
  static const palomito = [
    [Offset(5, 12.5), Offset(10, 17.5), Offset(19, 7)],
  ];

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(tamano),
    painter: _TrazoPainter(color: color, lineas: lineas),
  );
}

class _TrazoPainter extends CustomPainter {
  final Color color;
  final List<List<Offset>> lineas;
  const _TrazoPainter({required this.color, required this.lineas});

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 24;
    final pincel = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5 * k
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (final linea in lineas) {
      final camino = Path()..moveTo(linea.first.dx * k, linea.first.dy * k);
      for (final p in linea.skip(1)) {
        camino.lineTo(p.dx * k, p.dy * k);
      }
      canvas.drawPath(camino, pincel);
    }
  }

  @override
  bool shouldRepaint(_TrazoPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.lineas != lineas;
}

/// Casilla de 24 con radio 8. Va en el acento de la pantalla (teal profundo
/// en claro, turquesa en oscuro) por la misma razón que el botón. Sin marcar
/// solo lleva el contorno, en el texto secundario para que se vea.
class _CasillaAcceso extends StatelessWidget {
  final ColoresAcceso colores;
  final bool marcada;
  const _CasillaAcceso({required this.colores, required this.marcada});

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('casilla-acceso'),
    width: 24,
    height: 24,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: marcada ? colores.accion : null,
      borderRadius: BorderRadius.circular(8),
      border: marcada ? null : Border.all(color: colores.texto2, width: 1.5),
    ),
    child: marcada
        ? _TrazoFino(
            tamano: 16,
            color: colores.sobreAccion,
            lineas: _TrazoFino.palomito,
          )
        : null,
  );
}

/// Campo de Acceso según la maqueta: caja de 64 con la etiqueta DENTRO, encima
/// del valor. Es un widget aparte de [_CampoAcceso] porque Cuenta reutiliza
/// ese y su anatomía (etiqueta fuera de la caja) no debe cambiar.
class _CampoAccesoCaja extends StatefulWidget {
  final ColoresAcceso colores;
  final Key? claveCampo;
  final Key? claveCaja;
  final TextEditingController controller;
  final FocusNode? focusNode;
  final String label;
  final IconData icon;
  final String? error;
  final bool obscureText;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final Iterable<String>? autofillHints;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final Widget? suffix;

  const _CampoAccesoCaja({
    required this.colores,
    required this.controller,
    required this.label,
    required this.icon,
    this.claveCampo,
    this.claveCaja,
    this.focusNode,
    this.error,
    this.obscureText = false,
    this.keyboardType,
    this.textInputAction,
    this.autofillHints,
    this.onChanged,
    this.onSubmitted,
    this.suffix,
  });

  @override
  State<_CampoAccesoCaja> createState() => _CampoAccesoCajaState();
}

class _CampoAccesoCajaState extends State<_CampoAccesoCaja> {
  // El campo de servidor no trae foco propio y la caja entera tiene que
  // poder enfocarlo al tocarla.
  FocusNode? _propio;
  FocusNode get _foco => widget.focusNode ?? (_propio ??= FocusNode());

  @override
  void dispose() {
    _propio?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colores;
    final error = widget.error;
    return ListenableBuilder(
      listenable: _foco,
      builder: (context, _) {
        final enfocado = _foco.hasFocus;
        final color = error != null
            ? c.avisoFilo
            : enfocado
            ? c.accion
            : c.borde;
        // Enfocado o con error el borde sube a 2 y el relleno baja 1, así la
        // caja no cambia de tamaño ni empuja a la de abajo.
        final grueso = enfocado || error != null;
        final extra = grueso ? 1.0 : 0.0;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _foco.requestFocus,
                  child: Container(
                    key: widget.claveCaja,
                    constraints: const BoxConstraints(minHeight: 64),
                    padding: EdgeInsets.symmetric(
                      horizontal: 16 - extra,
                      vertical: 12 - extra,
                    ),
                    decoration: BoxDecoration(
                      color: c.campo,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: color, width: grueso ? 2 : 1),
                    ),
                    child: Row(
                      children: [
                        Icon(widget.icon, size: 18, color: c.texto2),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              ExcludeSemantics(
                                child: Text(
                                  widget.label,
                                  style: TextStyle(
                                    fontSize: 12,
                                    height: 1.33,
                                    color: c.texto2,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 2),
                              MergeSemantics(
                                child: Semantics(
                                  label: widget.label,
                                  child: TextField(
                                    key: widget.claveCampo,
                                    controller: widget.controller,
                                    focusNode: _foco,
                                    obscureText: widget.obscureText,
                                    keyboardType: widget.keyboardType,
                                    textInputAction: widget.textInputAction,
                                    autofillHints: widget.autofillHints,
                                    autocorrect: false,
                                    enableSuggestions: false,
                                    textCapitalization: TextCapitalization.none,
                                    onChanged: widget.onChanged,
                                    onSubmitted: widget.onSubmitted,
                                    cursorColor: c.accion,
                                    style: TextStyle(
                                      fontSize: 15,
                                      height: 1.33,
                                      color: c.texto,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                    decoration: const InputDecoration.collapsed(
                                      hintText: null,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        // Hueco del ojo: va aparte, encima de la caja, para que
                        // su área de toque de 44 no la estire de 64.
                        if (widget.suffix != null) const SizedBox(width: 30),
                      ],
                    ),
                  ),
                ),
                if (widget.suffix != null)
                  Positioned(
                    right: 3,
                    top: 10,
                    bottom: 10,
                    width: 44,
                    child: widget.suffix!,
                  ),
              ],
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 6, left: 4),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    error,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.45,
                      color: c.avisoTexto,
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Aviso de error de Acceso: fondo coral al 10 %, filo izquierdo de 2 y
/// esquinas redondeadas solo a la derecha. Un `Border` desigual no admite
/// `borderRadius`, de ahí el recorte con `ClipRRect`.
class _AvisoAcceso extends StatelessWidget {
  final ColoresAcceso colores;
  final ApiError error;
  const _AvisoAcceso({required this.colores, required this.error});

  @override
  Widget build(BuildContext context) {
    final estilo = TextStyle(
      fontSize: 14,
      height: 1.45,
      color: colores.avisoTexto,
    );
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Semantics(
        liveRegion: true,
        child: ClipRRect(
          borderRadius: const BorderRadius.horizontal(
            right: Radius.circular(12),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(color: colores.avisoFondo),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ColoredBox(
                    color: colores.avisoFilo,
                    child: const SizedBox(width: 2),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            error.mensaje,
                            style: estilo.copyWith(fontWeight: FontWeight.w500),
                          ),
                          if (error.pista != null) ...[
                            const SizedBox(height: 4),
                            Text(error.pista!, style: estilo),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Resultado de averiguar por qué falló la lectura del estado.
class _Diagnostico {
  /// Lo que se le dice a la persona.
  final ApiError error;

  /// La máquina está parada (lo dijo el control del servidor).
  final bool apagado;

  /// La máquina está encendida o encendiéndose pero la API aún no contesta.
  final bool arrancando;
  const _Diagnostico(
    this.error, {
    this.apagado = false,
    this.arrancando = false,
  });
}

class PanelNuevo extends StatefulWidget {
  final Future<void> Function(String motivo) onSesionCaducada;
  final Api? api;
  final EstadoAula? datosIniciales;
  final bool cargarAlIniciar;
  final bool servidorApagadoInicial;
  final int tabInicial;

  /// Quien espera, con el teléfono guardado, a que el laboratorio esté
  /// disponible tras Encender. Se inyecta para poder probarlo sin Android.
  final VigiaLaboratorio vigilancia;

  const PanelNuevo({
    super.key,
    required this.onSesionCaducada,
    this.vigilancia = const VigiaLaboratorio(),
    this.api,
    this.datosIniciales,
    this.cargarAlIniciar = true,
    this.servidorApagadoInicial = false,
    this.tabInicial = 0,
  });

  @override
  State<PanelNuevo> createState() => _PanelNuevoState();
}

class _PanelNuevoState extends State<PanelNuevo> with WidgetsBindingObserver {
  late final Api _api;
  EstadoAula? _datos;
  ApiError? _error;
  Timer? _timer;
  bool _cargando = true;
  bool _refrescando = false;
  bool _apagado = false;
  bool _transicion = false;

  /// Hay una espera con aviso en marcha (la notificación "Encendiendo…").
  bool _avisaraAlTerminar = false;

  /// El usuario no dio permiso de notificaciones al pulsar Encender.
  bool _permisoDenegado = false;
  int _tab = 0;
  String? _servicioAbrir;
  DateTime? _ultimaLectura;
  bool _barraComprimida = false;
  double _recorridoBarra = 0;
  int _direccionBarra = 0;
  int _lectura = 0;
  bool _caducidadNotificada = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _api = widget.api ?? Api.sesion();
    _datos = widget.datosIniciales;
    _apagado = widget.servidorApagadoInicial;
    _tab = widget.tabInicial.clamp(0, 4);
    _cargando = _datos == null && !_apagado;
    if (ajustes.sesionCaducada) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _notificarSesionCaducada(),
      );
    } else if (widget.cargarAlIniciar) {
      _cargar();
      _programar();
    }
  }

  void _programar() {
    _timer?.cancel();
    _timer = Timer.periodic(
      Duration(seconds: ajustes.refrescoSeg),
      (_) => _cargar(silencioso: true),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _timer?.cancel();
    } else if (state == AppLifecycleState.resumed) {
      if (ajustes.sesionCaducada) {
        _timer?.cancel();
        unawaited(_notificarSesionCaducada());
      } else if (widget.cargarAlIniciar) {
        _cargar(silencioso: true);
        _programar();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant PanelNuevo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.servidorApagadoInicial != widget.servidorApagadoInicial ||
        oldWidget.datosIniciales != widget.datosIniciales) {
      _apagado = widget.servidorApagadoInicial;
      _datos = widget.datosIniciales;
      _cargando = _datos == null && !_apagado;
    }
  }

  Future<void> _cargar({bool silencioso = false}) async {
    if (!mounted) return;
    if (ajustes.sesionCaducada) {
      await _notificarSesionCaducada();
      return;
    }
    final mia = ++_lectura;
    setState(() {
      _refrescando = true;
      if (!silencioso && _datos == null) _cargando = true;
    });
    try {
      final json = await _api.estado();
      if (!mounted || mia != _lectura) return;
      setState(() {
        _datos = EstadoAula.fromJson(json);
        _error = null;
        _apagado = false;
        _transicion = false;
        _cargando = false;
        _refrescando = false;
        _ultimaLectura = DateTime.now();
      });
    } on ApiError catch (e) {
      if (!mounted || mia != _lectura) return;
      if (e.requiereNuevaSesion) {
        await _notificarSesionCaducada();
        return;
      }
      if (e.sinPermiso && ajustes.esSupabase) {
        // La cuenta perdió permisos (o toda la cuenta) desde que entró.
        final sigue = await ajustes.revisarPermisos();
        if (!mounted || mia != _lectura) return;
        if (!sigue) {
          await _notificarSesionCaducada(
            ajustes.avisoAcceso ?? 'Tu cuenta ya no tiene acceso a la app.',
          );
          return;
        }
      }
      final diagnostico = await _diagnosticar(e);
      if (!mounted || mia != _lectura) return;
      setState(() {
        _error = diagnostico.error;
        _apagado = diagnostico.apagado;
        if (diagnostico.apagado) _datos = null;
        if (diagnostico.arrancando) {
          // `running` de AWS no es "listo": hasta que la API responda se dice
          // "arrancando". Se vuelve a mirar cada 10 s (ver _encender).
          _transicion = true;
          _timer?.cancel();
          _timer = Timer.periodic(
            const Duration(seconds: 10),
            (_) => _cargar(silencioso: true),
          );
        }
        _cargando = false;
        _refrescando = false;
      });
    }
  }

  /// Qué es lo que falla, separando lo que sí se sabe de lo que no.
  ///
  /// La API no contesta por muchas causas y cada una pide algo distinto:
  /// máquina apagada, máquina arrancando, API caída con la máquina encendida,
  /// control del servidor (Lambda) caído, Supabase caído o el propio teléfono
  /// sin internet. Nunca se afirma una causa que no se comprobó: si la Lambda
  /// tampoco contesta, no se dice "apagado", se dice que no se pudo consultar.
  Future<_Diagnostico> _diagnosticar(ApiError e) async {
    if (e.supabaseCaido) {
      return _Diagnostico(
        ApiError(
          'El servicio de cuentas no responde',
          'No se puede comprobar tu permiso ahora. Los datos que ya tienes siguen ahí; las acciones se rechazan hasta que vuelva.',
        ),
      );
    }
    if (e.sinPermiso) return _Diagnostico(e);
    if (!e.servidorNoResponde) return _Diagnostico(e);

    final puedeConsultar =
        ajustes.esSupabase &&
        ajustes.puede('infraestructura.consultar') &&
        ajustes.controlServidorConfigurado;
    EstadoServidorLambda? maquina;
    ApiError? falloControl;
    if (puedeConsultar) {
      try {
        maquina = await _api.controlarServidor(
          url: ajustes.lambdaUrl,
          accion: 'estado',
        );
      } on ApiError catch (c) {
        falloControl = c;
      }
    }
    switch (maquina?.estado) {
      case 'stopped' || 'stopping' || 'shutting-down' || 'terminated':
        return _Diagnostico(e, apagado: true);
      case 'pending':
        return _Diagnostico(e, arrancando: true);
      case 'running':
        // Encendida pero sin API. Si se acaba de pedir encender, es el arranque
        // normal; si no, la API está caída con la máquina viva.
        if (_transicion) return _Diagnostico(e, arrancando: true);
        return _Diagnostico(
          ApiError(
            'La máquina está encendida pero la API no responde',
            'El servicio de supervisión no contesta. Si acaba de arrancar, espera un momento.',
          ),
        );
      default:
        break;
    }

    // No se supo el estado de la máquina. Antes de culpar al servidor, ¿hay
    // internet en el teléfono?
    // Un 502/503/504 ya es una respuesta (la puerta de entrada contestó), así
    // que hay red: solo se sondea cuando no hubo respuesta de ningún tipo.
    var hayRed = true;
    if (e.sinRespuesta) {
      final sondas = <Uri>[];
      try {
        sondas.add(_api.urlSalud);
      } catch (_) {}
      final lambda = Uri.tryParse(ajustes.lambdaUrl);
      if (lambda != null && lambda.hasAuthority) sondas.add(lambda);
      final supabase = Uri.tryParse('$supabaseUrl/auth/v1/health');
      if (supabase != null) sondas.add(supabase);
      hayRed = sondas.isEmpty ? true : await _api.hayInternet(sondas);
    }
    if (!hayRed) {
      return _Diagnostico(
        ApiError.conMotivo(
          'El teléfono no tiene conexión',
          'No llega ni a internet. No es el servidor: comprueba tu conexión.',
          null,
          'sin_internet',
        ),
      );
    }
    if (falloControl != null) {
      return _Diagnostico(
        ApiError(
          'No se pudo consultar el servidor',
          'Ni la API ni el control del servidor contestan, así que no se sabe si está apagado. No se muestra ningún dato porque no hay ninguno.',
          null,
          true,
        ),
      );
    }
    return _Diagnostico(e);
  }

  Future<void> _notificarSesionCaducada([String? motivo]) async {
    if (_caducidadNotificada || !mounted) return;
    _caducidadNotificada = true;
    _timer?.cancel();
    // El token de la vigilancia ya no sirve y no debe seguir en el servicio.
    unawaited(widget.vigilancia.cancelar());
    await widget.onSesionCaducada(
      motivo ?? 'Tu sesión caducó. Inicia sesión de nuevo.',
    );
  }

  Future<void> _encender() async {
    if (!_puedeEncender) return;

    setState(() {
      _transicion = true;
      _avisaraAlTerminar = false;
      _permisoDenegado = false;
    });

    // El permiso se pide aquí, al pulsar Encender, que es cuando se entiende
    // para qué es. Si lo deniega, la pantalla se actualiza igual; solo se
    // pierde el aviso con el teléfono guardado.
    var permiso = false;
    if (ajustes.avisoEncendido) {
      permiso = await widget.vigilancia.pedirPermiso();
      if (!mounted || _caducidadNotificada) return;
      setState(() => _permisoDenegado = !permiso);
    }
    try {
      await _api.controlarServidor(url: ajustes.lambdaUrl, accion: 'encender');
      if (!mounted || _caducidadNotificada) return;
      _timer?.cancel();
      _timer = Timer.periodic(
        const Duration(seconds: 10),
        (_) => _cargar(silencioso: true),
      );
      // Solo cuando la Lambda ya aceptó el encendido: si falló, no hay nada
      // que esperar.
      if (permiso) {
        final iniciada = await widget.vigilancia.vigilar(
          estado: _api.urlEstado,
          token: ajustes.token,
        );
        if (mounted) setState(() => _avisaraAlTerminar = iniciada);
      }
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => _transicion = false);
      if (e.requiereNuevaSesion) {
        await _notificarSesionCaducada();
      } else {
        _mostrarError(e);
        if (e.sinPermiso) unawaited(_alRevocarse());
      }
    }
  }

  /// ¿Esta sesión puede encender? Con permiso explícito y la Function URL.
  bool get _puedeEncender =>
      ajustes.esSupabase &&
      ajustes.puede('infraestructura.encender') &&
      ajustes.controlServidorConfigurado;

  /// Tras un 403: leer de nuevo los permisos para que los botones que ya no
  /// corresponden dejen de pintarse. Si la cuenta entera perdió el acceso,
  /// se vuelve a Acceso con el motivo.
  Future<void> _alRevocarse() async {
    if (!ajustes.esSupabase) return;
    final sigue = await ajustes.revisarPermisos();
    if (!mounted) return;
    if (!sigue) {
      await _notificarSesionCaducada(
        ajustes.avisoAcceso ?? 'Tu cuenta ya no tiene acceso a la app.',
      );
    } else {
      setState(() {});
    }
  }

  void _mostrarError(ApiError e) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('${e.mensaje}${e.pista == null ? '' : '\n${e.pista}'}'),
      ),
    );
  }

  void _irSistema([String? servicio]) {
    setState(() {
      _tab = 1;
      _servicioAbrir = servicio;
      _reiniciarBarra();
    });
  }

  void _reiniciarBarra() {
    _barraComprimida = false;
    _recorridoBarra = 0;
    _direccionBarra = 0;
  }

  bool _alDesplazar(ScrollNotification notificacion) {
    if (notificacion.metrics.axis != Axis.vertical) return false;
    if (notificacion is ScrollStartNotification ||
        notificacion is ScrollEndNotification) {
      _recorridoBarra = 0;
      _direccionBarra = 0;
      return false;
    }
    if (notificacion is! ScrollUpdateNotification) return false;
    final delta = notificacion.scrollDelta ?? 0;
    if (delta.abs() < 0.1) return false;
    final direccion = delta > 0 ? 1 : -1;
    if (direccion != _direccionBarra) {
      _direccionBarra = direccion;
      _recorridoBarra = 0;
    }
    _recorridoBarra += delta.abs();
    if (_recorridoBarra < 12) return false;
    _recorridoBarra = 0;
    final comprimir = direccion > 0;
    if (comprimir != _barraComprimida && mounted) {
      setState(() => _barraComprimida = comprimir);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final titulos = [
      'Laboratorio',
      'Sistema',
      'Escritorios',
      'Actividad',
      'Avisos',
    ];
    // Atrás desde Sistema, Escritorios, Actividad o Avisos vuelve a Inicio, y
    // solo desde Inicio sale de la app. Es lo que hace cualquier app con
    // secciones en Android; sin esto el gesto sacaba al usuario del todo desde
    // una sección que apenas había abierto. `canPop` se aparta solo cuando ya
    // se está en Inicio, para que ahí siga valiendo el atrás del sistema
    // (volver al escritorio del teléfono, con su animación).
    return PopScope(
      canPop: _tab == 0,
      onPopInvokedWithResult: (salio, _) {
        if (salio) return;
        setState(() {
          _tab = 0;
          _servicioAbrir = null;
          _reiniciarBarra();
        });
      },
      child: Scaffold(
        backgroundColor: _fondo(context),
        appBar: AppBar(
          title: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Flexible, no Text a secas: a 320 px con el texto al 130% el
              // titulo mas el indicador se salian 83 px por la derecha.
              Flexible(
                child: Text(
                  titulos[_tab],
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w500),
                ),
              ),
              // El aviso de "estoy releyendo" vive aqui y no dentro de la
              // tarjeta: en la tarjeta caia por debajo del pliegue y no se veia
              // precisamente cuando el usuario esta esperando el dato.
              if (_refrescando && _datos != null) ...[
                const SizedBox(width: 10),
                const SizedBox.square(
                  dimension: 15,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ],
            ],
          ),
          actions: [
            Hundible(
              escala: 0.93,
              child: IconButton(
                tooltip: 'Cuenta',
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => PantallaCuenta(
                      onCerrarSesion: () async {
                        await widget.vigilancia.cancelar();
                        await ajustes.cerrarSesion();
                        if (context.mounted) Navigator.of(context).pop();
                        await widget.onSesionCaducada('Sesión cerrada.');
                      },
                    ),
                  ),
                ),
                icon: const Icon(Icons.account_circle_outlined),
              ),
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: NotificationListener<ScrollNotification>(
          onNotification: _alDesplazar,
          child: KeyedSubtree(
            key: const Key('contenido-panel'),
            child: _contenido(),
          ),
        ),
        bottomNavigationBar: _BarraSecciones(
          indice: _tab,
          avisos: _apagado ? 0 : _datos?.avisosQueCuentan.length ?? 0,
          comprimida: _barraComprimida,
          onCambiar: (i) => setState(() {
            _tab = i;
            // Una pestaña tocada a mano no repite el servicio que pidió un aviso.
            _servicioAbrir = null;
            _reiniciarBarra();
          }),
        ),
      ),
    );
  }

  Widget _contenido() {
    if (_cargando && _datos == null && !_apagado && !_transicion) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_apagado || _transicion) {
      if (_tab == 0) {
        return _ServidorApagado(
          encendiendo: _transicion,
          conAviso: _avisaraAlTerminar,
          permisoDenegado: _permisoDenegado,
          puedeEncender: _puedeEncender,
          onEncender: _encender,
        );
      }
      return const _EstadoVacio(
        icono: Icons.power_settings_new,
        titulo: 'El servidor está apagado',
        detalle:
            'Esta información volverá a estar disponible cuando el servidor arranque.',
      );
    }
    if (_datos == null && _error != null) {
      return _ErrorCompleto(error: _error!, onReintentar: _cargar);
    }
    final datos = _datos;
    if (datos == null) return const SizedBox.shrink();
    final vista = switch (_tab) {
      0 => _VistaInicio(
        datos: datos,
        onRefrescar: _cargar,
        onSistema: _irSistema,
        onAvisos: () => setState(() {
          _tab = 4;
          _servicioAbrir = null;
          _reiniciarBarra();
        }),
        onAccion: _accionEscritorio,
      ),
      1 => _VistaSistema(datos: datos, servicioAbrir: _servicioAbrir),
      2 => _VistaEscritorios(datos: datos, onAccion: _accionEscritorio),
      3 =>
        ajustes.puede('auditoria.consultar')
            ? _VistaActividad(
                api: _api,
                onSesionCaducada: widget.onSesionCaducada,
              )
            : const _EstadoVacio(
                icono: Icons.lock_outline,
                titulo: 'La actividad es solo para maestros y administradores',
                detalle: 'Tu cuenta no tiene permiso para ver este historial.',
              ),
      _ => _VistaAvisos(
        datos: datos,
        onServicio: _irSistema,
        cargarResueltos: () async =>
            HistorialAvisos.fromJson(await _api.avisos(estado: 'resuelta')),
        // Mismo criterio que _accionEscritorio: solo admin y maestro.
        onReconocer: ajustes.puede('avisos.reconocer') ? _reconocerAviso : null,
      ),
    };
    return Stack(
      fit: StackFit.expand,
      children: [
        vista,
        if (_error != null)
          Positioned(
            left: _margen,
            right: _margen,
            bottom: 8,
            child: _SinConexion(
              ultima: _ultimaLectura ?? datos.generado,
              titulo: _tituloSinConexion(_error!),
            ),
          ),
      ],
    );
  }

  /// Qué dice el aviso sobre datos viejos. "Sin conexión" solo cuando de
  /// verdad no hubo respuesta: con un 403 o con Supabase caído la API SÍ
  /// contestó, y decir que no hay conexión mandaría a la persona a mirar su
  /// wifi.
  String _tituloSinConexion(ApiError e) {
    if (e.supabaseCaido) return 'El servicio de cuentas no responde';
    if (e.sinPermiso) return 'Tu cuenta ya no tiene permiso para esto';
    if (e.motivo == 'sin_internet') return 'El teléfono no tiene conexión';
    if (e.servidorNoResponde) return 'El servidor no responde';
    return 'Sin conexión';
  }

  Future<void> _reconocerAviso(Alerta aviso) async {
    if (!ajustes.puede('avisos.reconocer') || !aviso.sePuedeReconocer) return;
    try {
      await _api.reconocerAviso(actor: ajustes.usuario, id: aviso.id);
      await _cargar(silencioso: true);
    } on ApiError catch (e) {
      if (e.requiereNuevaSesion) {
        await widget.onSesionCaducada(
          'Tu sesión caducó. Inicia sesión de nuevo.',
        );
      } else if (e.sinPermiso) {
        _mostrarError(e);
        unawaited(_alRevocarse());
      } else if (e.codigo == 409) {
        // Se resolvió mientras la pantalla seguía mostrándolo abierto.
        await _cargar(silencioso: true);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Ese aviso ya se había resuelto.')),
          );
        }
      } else {
        _mostrarError(e);
      }
    }
  }

  Future<void> _accionEscritorio(String accion, Conexion conexion) async {
    final usuario = conexion.propietario ?? conexion.usuario;
    if (usuario == null || usuario.isEmpty) return;
    final propio =
        conexion.propietario == ajustes.usuario ||
        conexion.usuario == ajustes.usuario;
    // Cada acción tiene su permiso. Un alumno (login de Guacamole) solo puede
    // observar su propio escritorio.
    final permitido =
        ajustes.puede(_permisoDeAccion[accion] ?? '') ||
        (accion == 'observar' && ajustes.soloSuEscritorio && propio);
    if (!permitido) return;
    if (accion == 'observar') {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PantallaEscritorio(
            conexion: conexion.conexion,
            usuario: conexion.usuario,
          ),
        ),
      );
      return;
    }
    final texto = _textoDeAccion(accion, conexion, usuario);
    if (texto != null) {
      final confirmado = await _confirmar(
        context,
        texto.titulo,
        texto.detalle,
        texto.boton,
        peligro: accion == 'expulsar',
      );
      if (!confirmado) return;
    }
    try {
      if (accion == 'congelar') {
        await _api.congelar(actor: ajustes.usuario, usuario: usuario);
      } else if (accion == 'descongelar') {
        await _api.descongelar(actor: ajustes.usuario, usuario: usuario);
      } else if (accion == 'expulsar') {
        final r = await _api.expulsar(actor: ajustes.usuario, usuario: usuario);
        _avisar(_resultadoRetirar(usuario, r));
      } else if (accion == 'readmitir') {
        await _api.readmitir(actor: ajustes.usuario, usuario: usuario);
        _avisar('$usuario readmitido. Ya puede volver a entrar.');
      }
      await _cargar(silencioso: true);
    } on ApiError catch (e) {
      if (e.requiereNuevaSesion) {
        await widget.onSesionCaducada(
          'Tu sesión caducó. Inicia sesión de nuevo.',
        );
      } else {
        _mostrarError(accion == 'readmitir' ? _errorReadmitir(e, usuario) : e);
        if (e.sinPermiso) unawaited(_alRevocarse());
        // Un 409 o un 400 pueden venir de una lista vieja: se vuelve a leer.
        if (accion == 'readmitir' && !e.sinPermiso) {
          unawaited(_cargar(silencioso: true));
        }
      }
    }
  }

  void _avisar(String texto) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(texto), duration: const Duration(seconds: 6)),
    );
  }

  /// Qué pasó de verdad al retirar. La API bloquea la cuenta primero y cierra
  /// la sesión después: si lo segundo falla, responde 200 con `aviso` y el
  /// alumno puede seguir conectado. Eso se dice con las palabras del servidor.
  String _resultadoRetirar(String usuario, Map<String, dynamic> r) {
    final aviso = r['aviso'];
    if (aviso is String && aviso.trim().isNotEmpty) {
      return '${aviso.trim()}\n$usuario podría seguir conectado.';
    }
    final cerradas = r['sesiones_cerradas'];
    if (cerradas is num && cerradas == 0) {
      return '$usuario retirado. Su cuenta quedó bloqueada y no tenía sesión abierta.';
    }
    if (cerradas is num) {
      return '$usuario retirado. Su cuenta quedó bloqueada y se cerró su sesión.';
    }
    return '$usuario retirado. Su cuenta quedó bloqueada.';
  }

  /// Los tres errores propios de Readmitir, con lo que hay que hacer.
  ApiError _errorReadmitir(ApiError e, String usuario) {
    if (e.codigo == 409) {
      return ApiError(
        'Ahora no se puede readmitir a $usuario',
        e.pista ??
            'El laboratorio no lo permite en este momento. Inténtalo en un rato.',
        409,
      );
    }
    if (e.codigo == 400) {
      return ApiError(
        'El nombre de $usuario no es válido para el servidor',
        'Actualiza la lista y vuelve a intentarlo.',
        400,
      );
    }
    return e;
  }
}

/// Textos de confirmación. Cada acción dice lo que va a pasar, no lo que hace
/// la pantalla. Observar y Reanudar no confirman: no quitan nada a nadie.
({String titulo, String detalle, String boton})? _textoDeAccion(
  String accion,
  Conexion conexion,
  String usuario,
) => switch (accion) {
  'congelar' => (
    titulo: '¿Congelar ${conexion.conexion}?',
    detalle:
        'Se detiene todo lo que está haciendo, sin perder nada. Mientras esté congelado nadie puede verlo, ni tú. Se continúa con Reanudar.',
    boton: 'Congelar',
  ),
  'expulsar' => (
    titulo: '¿Retirar a $usuario?',
    detalle:
        'Se corta su conexión y se bloquea su cuenta: no podrá volver a entrar hasta que lo readmitas. Su escritorio sigue encendido con su trabajo dentro. Puedes deshacerlo con Readmitir.',
    boton: 'Retirar',
  ),
  'readmitir' => (
    titulo: '¿Readmitir a $usuario?',
    detalle:
        'Se desbloquea su cuenta y podrá volver a entrar a su escritorio. Su trabajo sigue donde lo dejó.',
    boton: 'Readmitir',
  ),
  _ => null,
};

/// Permiso que exige cada acción sobre un escritorio.
const _permisoDeAccion = {
  'observar': 'escritorios.observar',
  'congelar': 'sesiones.congelar',
  'descongelar': 'sesiones.descongelar',
  'expulsar': 'sesiones.expulsar',
  'readmitir': 'sesiones.readmitir',
};

class _BarraSecciones extends StatelessWidget {
  final int indice;
  final int avisos;
  final bool comprimida;
  final ValueChanged<int> onCambiar;
  const _BarraSecciones({
    required this.indice,
    required this.avisos,
    required this.comprimida,
    required this.onCambiar,
  });

  static const _items = [
    ('Inicio', Icons.home_outlined, Icons.home),
    ('Sistema', Icons.dns_outlined, Icons.dns),
    ('Escritorios', Icons.desktop_windows_outlined, Icons.desktop_windows),
    ('Actividad', Icons.history, Icons.history),
    ('Avisos', Icons.notifications_outlined, Icons.notifications),
  ];

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(12, 5, 12, 10),
      // heightFactor: 1 NO es opcional. Scaffold mide bottomNavigationBar con
      // constraints sueltas de todo el alto disponible, y un Center sin
      // heightFactor se las queda enteras: la barra decia medir 482 px, el
      // cuerpo se quedaba con 0 y la app salia en blanco con la barra puesta.
      // Con heightFactor: 1 se ajusta al alto de su hijo (62) y centra solo
      // en horizontal, que es lo unico que hacia falta.
      child: Center(
        heightFactor: 1,
        child: LayoutBuilder(
          builder: (context, caja) {
            // Con el texto del sistema grande, 292 px no bastan para la
            // píldora de la pestaña activa: "Escritorios" salía recortado.
            // A tamaño normal el ancho no cambia (292); con el texto
            // ampliado crece lo que la etiqueta activa crece, sin pasar del
            // ancho disponible. Si no cabe ni así, las pestañas apagadas
            // ceden unos píxeles (hasta 36). Comprimida no crece: ahí la
            // barra se estrecha a propósito.
            final etiqueta = _items[indice].$1;
            final crece = comprimida
                ? 0.0
                : math.max(
                    0.0,
                    _anchoEtiqueta(
                          context,
                          etiqueta,
                          MediaQuery.textScalerOf(context),
                        ) -
                        _anchoEtiqueta(context, etiqueta, TextScaler.noScaling),
                  );
            final deseado = (comprimida ? 240.0 : 292.0) + crece;
            final ancho = math.min(deseado, caja.maxWidth);
            final apagada = (44 - (deseado - ancho) / 4).clamp(36.0, 44.0);
            return _construirBarra(context, ancho, apagada);
          },
        ),
      ),
    );
  }

  /// Ancho natural de la etiqueta de la pestaña activa con la escala dada.
  double _anchoEtiqueta(BuildContext context, String texto, TextScaler escala) {
    final estilo = DefaultTextStyle.of(
      context,
    ).style.merge(const TextStyle(fontSize: 11, fontWeight: FontWeight.w500));
    final pintor = TextPainter(
      text: TextSpan(text: texto, style: estilo),
      textScaler: escala,
      textDirection: Directionality.of(context),
      maxLines: 1,
    )..layout();
    return pintor.width;
  }

  Widget _construirBarra(BuildContext context, double ancho, double apagada) {
    final t = Theme.of(context).extension<Tono>()!;
    final sinAnimaciones = MediaQuery.disableAnimationsOf(context);
    return AnimatedContainer(
      key: const Key('barra-secciones'),
      width: ancho,
      height: 62,
      duration: sinAnimaciones ? Duration.zero : Mov.barra,
      curve: curvaAr,
      decoration: BoxDecoration(
        color: _superficie(context),
        borderRadius: BorderRadius.circular(999),
        boxShadow: Theme.of(context).brightness == Brightness.dark
            ? null
            : const [
                BoxShadow(
                  color: Color(0x1A182022),
                  blurRadius: 22,
                  offset: Offset(0, 8),
                ),
              ],
      ),
      padding: EdgeInsets.symmetric(
        horizontal: comprimida ? 0 : 6,
        vertical: 6,
      ),
      child: Row(
        children: List.generate(_items.length, (i) {
          final activo = indice == i;
          final item = _items[i];
          final boton = Tooltip(
            message: item.$1,
            child: Semantics(
              selected: activo,
              button: true,
              label: item.$1,
              child: Hundible(
                child: InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: () => onCambiar(i),
                  child: AnimatedContainer(
                    duration: Mov.de(context, Mov.barraColor),
                    curve: curvaAr,
                    constraints: const BoxConstraints(
                      minHeight: 48,
                      minWidth: 44,
                    ),
                    decoration: BoxDecoration(
                      color: activo ? t.ink : Colors.transparent,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 7),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Badge(
                          isLabelVisible: i == 4 && avisos > 0,
                          label: Text('$avisos'),
                          backgroundColor: t.crit,
                          child: Icon(
                            activo ? item.$3 : item.$2,
                            size: 21,
                            color: activo ? t.sobreInk : t.text3,
                          ),
                        ),
                        if (activo) ...[
                          const SizedBox(width: 5),
                          // La etiqueta aparece con un fundido (0,18 s): el
                          // ancho de la píldora cambia de golpe, pero el
                          // texto no salta a la vista.
                          Flexible(
                            child: TweenAnimationBuilder<double>(
                              tween: Tween(begin: 0, end: 1),
                              duration: Mov.de(context, Mov.selector),
                              curve: curvaAr,
                              builder: (context, o, hijo) =>
                                  Opacity(opacity: o, child: hijo),
                              child: Text(
                                item.$1,
                                maxLines: 1,
                                overflow: TextOverflow.fade,
                                softWrap: false,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: t.sobreInk,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
          if (!activo) return SizedBox(width: apagada, child: boton);
          return Expanded(child: boton);
        }),
      ),
    );
  }
}

/// Línea discreta cuando la API avisa de que el estado salió incompleto
/// (`incompleto: true`): lo que falta se ve como "Sin datos" más abajo, y esto
/// explica por qué. Sin `incompleto` no se construye nada.
class _AvisoIncompleto extends StatelessWidget {
  final EstadoAula datos;
  const _AvisoIncompleto({required this.datos});

  static String _nombre(String clave) => switch (clave) {
    'sesiones' => 'escritorios',
    final otra => otra,
  };

  @override
  Widget build(BuildContext context) {
    if (!datos.incompleto) return const SizedBox.shrink();
    final t = Theme.of(context).extension<Tono>()!;
    final que = datos.faltan.isEmpty
        ? ''
        : ': faltan ${datos.faltan.map(_nombre).join(', ')}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 11),
      child: Text(
        'Datos incompletos ahora mismo$que.',
        key: const Key('aviso-incompleto'),
        style: TextStyle(fontSize: 12.5, color: t.warnOn),
      ),
    );
  }
}

class _Tarjeta extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;
  final VoidCallback? onTap;
  const _Tarjeta({
    required this.child,
    this.padding = const EdgeInsets.all(17),
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final contenido = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: _superficie(context),
        borderRadius: BorderRadius.circular(_radioTarjeta),
        boxShadow: Theme.of(context).brightness == Brightness.dark
            ? null
            : const [
                BoxShadow(
                  color: Color(0x12182022),
                  blurRadius: 20,
                  offset: Offset(0, 8),
                ),
              ],
      ),
      child: child,
    );
    if (onTap == null) return contenido;
    return Semantics(
      button: true,
      child: Hundible(
        escala: 0.995,
        child: InkWell(
          borderRadius: BorderRadius.circular(_radioTarjeta),
          onTap: onTap,
          child: contenido,
        ),
      ),
    );
  }
}

/// Próximo apagado del servidor. Solo se construye si la API lo confirma.
class _TarjetaApagado extends StatelessWidget {
  final ApagadoPrevisto apagado;
  const _TarjetaApagado({required this.apagado});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<Tono>()!;
    final frase = 'O antes, tras ${apagado.inactividadMin} minutos sin uso.';
    return _Tarjeta(
      child: Semantics(
        container: true,
        label:
            'Próximo apagado a las ${apagado.hora}, en ${apagado.faltaTexto}. $frase',
        child: ExcludeSemantics(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Próximo apagado',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      frase,
                      style: TextStyle(fontSize: 12.5, color: t.text2),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    apagado.hora,
                    style: const TextStyle(
                      fontSize: 26,
                      height: 1.1,
                      fontWeight: FontWeight.w500,
                      letterSpacing: -0.65,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'en ${apagado.faltaTexto}',
                    style: TextStyle(fontSize: 12, color: t.text3),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _VistaInicio extends StatelessWidget {
  final EstadoAula datos;
  final Future<void> Function() onRefrescar;
  final void Function([String?]) onSistema;
  final VoidCallback onAvisos;
  final Future<void> Function(String, Conexion) onAccion;

  const _VistaInicio({
    required this.datos,
    required this.onRefrescar,
    required this.onSistema,
    required this.onAvisos,
    required this.onAccion,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<Tono>()!;
    final cpu = datos.recursos.cpu.porCiento;
    final memoria = datos.recursos.memoria;
    final sesiones = datos.sesiones;
    final alerta = datos.avisoDestacado;
    final abiertas = datos.avisosQueCuentan.length;
    final serviciosMal = datos.servicios
        .where((s) => s.estado != 'ok')
        .toList();
    return RefreshIndicator(
      onRefresh: onRefrescar,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(_margen, 4, _margen, 26),
        children: [
          _AvisoIncompleto(datos: datos),
          _Tarjeta(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Servidor del laboratorio',
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          if (_fichaServidor(memoria.totalMb)
                              case final ficha?) ...[
                            const SizedBox(height: 3),
                            Text(ficha, style: const TextStyle(fontSize: 12)),
                          ],
                        ],
                      ),
                    ),
                    _Pastilla(estado: datos.estado, texto: datos.estadoTexto),
                  ],
                ),
                const SizedBox(height: 15),
                Row(
                  children: [
                    Expanded(
                      child: _Medidor(
                        nombre: 'Procesador',
                        valor: cpu,
                        cifra: cpu == null ? '—' : '${cpu.round()}',
                        unidad: cpu == null ? null : '%',
                        semantica: cpu == null
                            ? 'Procesador sin datos'
                            : 'Procesador al ${cpu.round()} por ciento',
                        tono: tonoPorcentaje(cpu),
                      ),
                    ),
                    Expanded(
                      child: _Medidor(
                        nombre: 'Memoria',
                        valor: memoria.porCiento,
                        cifra: memoria.usadaMb == null
                            ? '—'
                            : '${memoria.usadaMb}',
                        unidad: memoria.usadaMb == null ? null : 'MB',
                        semantica:
                            memoria.usadaMb == null || memoria.totalMb == null
                            ? 'Memoria sin datos'
                            : '${memoria.usadaMb} de ${memoria.totalMb} megabytes usados',
                        tono: tonoPorcentaje(memoria.porCiento),
                      ),
                    ),
                    Expanded(
                      child: _Medidor(
                        nombre: 'Escritorios',
                        valor: !sesiones.ocupacionConocida
                            ? null
                            : sesiones.ocupados * 100 / sesiones.limite,
                        cifra: !sesiones.ocupacionConocida
                            ? '—'
                            : '${sesiones.ocupados}',
                        unidad: !sesiones.ocupacionConocida
                            ? null
                            : '/${sesiones.limite}',
                        semantica: !sesiones.ocupacionConocida
                            ? 'Escritorios sin datos'
                            : '${sesiones.ocupados} de ${sesiones.limite} escritorios ocupados, ${sesiones.libres} libres',
                        tono: tonoEscritorios(sesiones.libres),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (alerta != null) ...[
            const SizedBox(height: 11),
            _Tarjeta(
              child: _AlertaContenido(
                alerta: alerta,
                horaEnTitulo: true,
                abiertas: abiertas,
                onVerAvisos: onAvisos,
              ),
            ),
          ],
          if (datos.apagado case final apagado?) ...[
            const SizedBox(height: 11),
            _TarjetaApagado(apagado: apagado),
          ],
          const SizedBox(height: 11),
          _Tarjeta(
            onTap: () => onSistema(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Servicios',
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    Icon(Icons.chevron_right, color: t.text3),
                  ],
                ),
                const SizedBox(height: 11),
                Row(
                  children: datos.servicios
                      .map(
                        (s) => Expanded(
                          child: Padding(
                            // `.puntos`: seis barras de 6 px con 5 de hueco.
                            padding: const EdgeInsets.symmetric(
                              horizontal: 2.5,
                            ),
                            child: Container(
                              height: 6,
                              decoration: BoxDecoration(
                                color: t.porClave(s.estado),
                                borderRadius: BorderRadius.circular(99),
                              ),
                            ),
                          ),
                        ),
                      )
                      .toList(),
                ),
                const SizedBox(height: 10),
                Text(
                  datos.servicios.isEmpty
                      ? 'Sin datos de servicios.'
                      : serviciosMal.isEmpty
                      ? 'Todos responden con normalidad.'
                      : '${serviciosMal.first.nombre}: ${serviciosMal.first.estadoTexto}',
                  style: TextStyle(fontSize: 12.5, color: t.text2),
                ),
              ],
            ),
          ),
          const SizedBox(height: 11),
          _Tarjeta(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Escritorios',
                  style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w500),
                ),
                const SizedBox(height: 6),
                Text(
                  sesiones.resumenListado,
                  style: TextStyle(fontSize: 12.5, color: t.text2),
                ),
                const SizedBox(height: 8),
                _ListaEscritorios(
                  conexiones: sesiones.conexiones,
                  sinLeer: sesiones.sinLeer,
                  onAccion: onAccion,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Medidor semicircular (`.med` del prototipo): el número va a 19 px y su
/// unidad a 12 px en gris, sube 26 px para quedar DENTRO del arco, y el
/// nombre va debajo. Con la unidad al mismo tamaño que la cifra, "871 MB"
/// chocaba contra el arco por los dos lados.
class _Medidor extends StatelessWidget {
  final String nombre;
  final double? valor;

  /// Solo el número ("871"); la unidad va aparte para poder bajarla a 12 px.
  final String cifra;
  final String? unidad;
  final String semantica;
  final TonoMedidor tono;
  const _Medidor({
    required this.nombre,
    required this.valor,
    required this.cifra,
    required this.semantica,
    required this.tono,
    this.unidad,
  });

  // Caja del dibujo del prototipo: viewBox 100 x 58, máximo 104 px de ancho.
  static const _anchoMax = 104.0;
  static const _proporcion = 58 / 100;
  static const _subida = 26.0;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<Tono>()!;
    final color = switch (tono) {
      TonoMedidor.ok => t.ok,
      TonoMedidor.warn => t.warn,
      TonoMedidor.crit => t.crit,
      TonoMedidor.sinDato => t.text3,
    };
    final escala = MediaQuery.textScalerOf(context);
    final lineaCifra = escala.scale(19) * 1.2;
    return Semantics(
      label: semantica,
      excludeSemantics: true,
      child: Column(
        children: [
          LayoutBuilder(
            builder: (context, caja) {
              final ancho = math.min(caja.maxWidth, _anchoMax);
              final alto = ancho * _proporcion;
              // Si el texto crece con la escala del sistema, la caja crece
              // con él en vez de pisar el nombre de debajo.
              final extra = math.max(0.0, lineaCifra - _subida);
              return SizedBox(
                width: ancho,
                height: alto + extra,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned(
                      left: 0,
                      top: 0,
                      width: ancho,
                      height: alto,
                      // El arco crece desde cero al entrar y, en cada lectura
                      // nueva, va del valor que tenía al nuevo (el Tween
                      // implícito arranca desde lo que hay en pantalla, no
                      // desde cero). Si cambia de tono, el color se funde
                      // aparte, más despacio, como `stroke .4s` del prototipo.
                      // Sin dato no hay nada que animar: solo la pista.
                      child: TweenAnimationBuilder<Color?>(
                        tween: ColorTween(end: color),
                        duration: Mov.de(context, Mov.arcoColor),
                        curve: curvaAr,
                        builder: (context, colorArco, _) =>
                            TweenAnimationBuilder<double>(
                              tween: Tween<double>(
                                begin: 0,
                                end: valor == null
                                    ? 0
                                    : (valor! / 100).clamp(0, 1).toDouble(),
                              ),
                              duration: Mov.de(context, Mov.arco),
                              curve: curvaAr,
                              builder: (context, p, _) => CustomPaint(
                                painter: _ArcoPainter(
                                  progreso: valor == null ? null : p,
                                  color: colorArco ?? color,
                                  pista: t.line,
                                ),
                              ),
                            ),
                      ),
                    ),
                    Positioned(
                      left: ancho * 0.17,
                      right: ancho * 0.17,
                      top: alto - _subida,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text.rich(
                          TextSpan(
                            text: cifra,
                            children: [
                              if (unidad != null)
                                TextSpan(
                                  text: unidad,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w400,
                                    letterSpacing: 0,
                                    color: t.text3,
                                  ),
                                ),
                            ],
                          ),
                          maxLines: 1,
                          style: const TextStyle(
                            fontSize: 19,
                            height: 1.2,
                            fontWeight: FontWeight.w500,
                            letterSpacing: -0.38,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 7),
          Text(
            nombre,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11.5, color: t.text3),
          ),
        ],
      ),
    );
  }
}

class _ArcoPainter extends CustomPainter {
  final double? progreso;
  final Color color;
  final Color pista;
  const _ArcoPainter({
    required this.progreso,
    required this.color,
    required this.pista,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // Mismas coordenadas que el SVG del prototipo (viewBox 100 x 58, arco de
    // radio 40 centrado en 50,50, trazo de 9), escaladas al ancho real.
    final k = size.width / 100;
    final centro = Offset(50 * k, 50 * k);
    final rect = Rect.fromCircle(center: centro, radius: 40 * k);
    final trazo = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 9 * k
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, math.pi, math.pi, false, trazo..color = pista);
    if (progreso != null) {
      canvas.drawArc(
        rect,
        math.pi,
        math.pi * progreso!,
        false,
        trazo..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(_ArcoPainter oldDelegate) =>
      oldDelegate.progreso != progreso ||
      oldDelegate.color != color ||
      oldDelegate.pista != pista;
}

/// Pastilla de estado (`.pastilla`): fondo suave y, encima, el color `*-on`
/// pensado para ese fondo. El punto toma el color del texto (currentColor en
/// el prototipo).
class _Pastilla extends StatelessWidget {
  final String estado;
  final String texto;
  const _Pastilla({required this.estado, required this.texto});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<Tono>()!;
    final color = t.sobreSuaveporClave(estado);
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 5, 10, 5),
      decoration: BoxDecoration(
        color: t.suaveporClave(estado),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              texto,
              style: TextStyle(
                fontSize: 11.5,
                color: color,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Pastilla tocable de 34 px con el área táctil de 44: el alto que se ve y el
/// alto que se toca no tienen por qué ser el mismo. Es lo que comparten los
/// filtros (.fl) y el selector de tema (.seg) del prototipo.
class _OpcionPastilla extends StatelessWidget {
  final String texto;
  final bool activa;
  final VoidCallback onTap;
  final Color fondo, colorTexto;
  final List<BoxShadow> sombra;
  final double alto;
  final bool expandir;
  const _OpcionPastilla({
    required this.texto,
    required this.activa,
    required this.onTap,
    required this.fondo,
    required this.colorTexto,
    required this.sombra,
    this.alto = 34,
    this.expandir = false,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: activa,
      label: texto,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
          child: Center(
            child: AnimatedContainer(
              duration: Mov.de(context, Mov.color),
              curve: curvaAr,
              width: expandir ? double.infinity : null,
              constraints: BoxConstraints(minHeight: alto),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: fondo,
                borderRadius: BorderRadius.circular(999),
                boxShadow: sombra,
              ),
              child: Text(
                texto,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: colorTexto,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

List<BoxShadow> _sombraPastilla(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? const []
    : const [
        BoxShadow(
          color: Color(0x0A182022),
          blurRadius: 2,
          offset: Offset(0, 1),
        ),
      ];

/// Filtros de Escritorios, Actividad y Avisos: la clase .fl del prototipo.
/// Una sola fila que se desplaza en horizontal; nunca se parte en renglones.
class _FilaFiltros<T> extends StatelessWidget {
  final List<(T, String)> opciones;
  final T valor;
  final ValueChanged<T> onCambiar;
  const _FilaFiltros({
    required this.opciones,
    required this.valor,
    required this.onCambiar,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<Tono>()!;
    final sombra = _sombraPastilla(context);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Row(
        children: [
          for (final (v, texto) in opciones) ...[
            _OpcionPastilla(
              texto: texto,
              activa: v == valor,
              onTap: () => onCambiar(v),
              fondo: v == valor ? t.ink : _superficie(context),
              colorTexto: v == valor ? t.sobreInk : t.text2,
              sombra: sombra,
            ),
            const SizedBox(width: 7),
          ],
        ],
      ),
    );
  }
}

/// Selector tipo iOS de Cuenta (claro/oscuro): la clase .seg del prototipo,
/// distinta de los filtros. En oscuro se invierte a propósito: el carril usa
/// el fondo y la opción elegida sube a surface-2; con los colores del modo
/// claro la activa quedaba MÁS oscura que el carril y parecía la apagada.
class _SelectorSegmentado<T> extends StatelessWidget {
  final List<(T, String)> opciones;
  final T valor;
  final ValueChanged<T> onCambiar;
  const _SelectorSegmentado({
    required this.opciones,
    required this.valor,
    required this.onCambiar,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<Tono>()!;
    final oscuro = Theme.of(context).brightness == Brightness.dark;
    final sombra = _sombraPastilla(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      decoration: BoxDecoration(
        color: oscuro ? _fondo(context) : t.surface2,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        children: [
          for (final (v, texto) in opciones)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: _OpcionPastilla(
                  texto: texto,
                  activa: v == valor,
                  onTap: () => onCambiar(v),
                  alto: 36,
                  expandir: true,
                  fondo: v != valor
                      ? Colors.transparent
                      : oscuro
                      ? t.surface2
                      : _superficie(context),
                  colorTexto: v == valor ? t.ink : t.text2,
                  sombra: v == valor ? sombra : const [],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _BotonAccion extends StatelessWidget {
  final IconData icono;
  final String texto;
  final VoidCallback? onPressed;
  final bool peligro;
  const _BotonAccion({
    super.key,
    required this.icono,
    required this.texto,
    required this.onPressed,
    this.peligro = false,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<Tono>()!;
    return Hundible(
      activo: onPressed != null,
      child: TextButton.icon(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          foregroundColor: peligro ? t.crit : t.ink,
          iconColor: peligro ? t.crit : t.text2,
          backgroundColor: peligro ? Colors.transparent : t.surface2,
          minimumSize: const Size(44, 44),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          textStyle: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w500,
          ),
          shape: const StadiumBorder(),
        ),
        icon: Icon(icono, size: 15),
        label: Text(texto),
      ),
    );
  }
}

class _AlertaContenido extends StatelessWidget {
  final Alerta alerta;

  /// En Inicio la hora va a la derecha del título (como el prototipo); en
  /// la lista de Avisos va debajo del texto.
  final bool horaEnTitulo;

  /// Avisos abiertos y destino de "Ver los N avisos". Solo Inicio los pasa.
  final int abiertas;
  final VoidCallback? onVerAvisos;
  const _AlertaContenido({
    required this.alerta,
    this.horaEnTitulo = false,
    this.abiertas = 0,
    this.onVerAvisos,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<Tono>()!;
    // Un aviso resuelto se ve apagado: ya no pide nada.
    final color = alerta.resuelta || alerta.tono == 'mute'
        ? t.text3
        : t.porClave(alerta.tono);
    final tiempo =
        _tiempoAviso(alerta, corto: horaEnTitulo) ??
        (alerta.desdeTexto.isEmpty ? null : alerta.desdeTexto);
    final hora = tiempo == null
        ? null
        : Text(
            tiempo,
            style: TextStyle(
              fontSize: 11.5,
              color: t.text3,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          );
    final titulo = Text(
      alerta.que,
      style: TextStyle(
        fontSize: 15.5,
        fontWeight: FontWeight.w500,
        height: 1.35,
        color: alerta.resuelta ? t.text2 : null,
      ),
    );
    final verAvisos = onVerAvisos != null && abiertas > 1;
    final cuerpo = Row(
      crossAxisAlignment: verAvisos
          ? CrossAxisAlignment.stretch
          : CrossAxisAlignment.start,
      children: [
        Container(
          width: 3,
          height: verAvisos ? null : 56,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(99),
          ),
        ),
        const SizedBox(width: 13),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (horaEnTitulo && hora != null)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: titulo),
                    const SizedBox(width: 10),
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: hora,
                    ),
                  ],
                )
              else
                titulo,
              if (alerta.consejo.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  alerta.consejo,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: t.text2,
                    height: 1.45,
                  ),
                ),
              ],
              if (!horaEnTitulo && hora != null) ...[
                const SizedBox(height: 8),
                hora,
              ],
              if (verAvisos) ...[
                const SizedBox(height: 14),
                Align(
                  alignment: Alignment.centerLeft,
                  child: _BotonAccion(
                    icono: Icons.notifications_outlined,
                    texto: 'Ver los $abiertas avisos',
                    onPressed: onVerAvisos,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
    return verAvisos ? IntrinsicHeight(child: cuerpo) : cuerpo;
  }
}

/// Ficha del servidor bajo el título de Inicio, solo con lo que la API
/// devuelve: la memoria total. El sistema operativo y el número de CPU no
/// llegan en `/api/v1/estado`, así que no se escriben.
String? _fichaServidor(int? totalMb) {
  // Sin dato no se rellena con una frase de adorno: simplemente no se dice.
  if (totalMb == null || totalMb <= 0) return null;
  // El kernel descuenta lo que reserva: una máquina de 1 GB informa unos
  // 950 MB, así que se redondea al GB más cercano.
  final gb = (totalMb / 1024).round();
  return gb >= 1 ? '$gb GB de memoria' : '$totalMb MB de memoria';
}

class _VistaSistema extends StatelessWidget {
  final EstadoAula datos;
  final String? servicioAbrir;
  const _VistaSistema({required this.datos, this.servicioAbrir});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<Tono>()!;
    final r = datos.recursos;
    final servicios = datos.servicios;
    final sinDatos = servicios.where((s) => s.estado == 'desconocido').length;
    final mal = servicios
        .where((s) => s.estado != 'ok' && s.estado != 'desconocido')
        .length;
    final usadaMb = r.memoria.usadaMb;
    final usadoGb = r.disco.usadoGb;
    final totalGb = r.disco.totalGb;
    return ListView(
      padding: const EdgeInsets.fromLTRB(_margen, 4, _margen, 26),
      children: [
        _AvisoIncompleto(datos: datos),
        _Tarjeta(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Recursos',
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w500),
              ),
              if (r.arranque.texto != '—') ...[
                const SizedBox(height: 3),
                Text(
                  'Encendido hace ${r.arranque.texto}',
                  style: TextStyle(fontSize: 12.5, color: t.text3),
                ),
              ],
              const SizedBox(height: 17),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _Medidor(
                      nombre: 'Procesador',
                      valor: r.cpu.porCiento,
                      cifra: r.cpu.porCiento == null
                          ? '—'
                          : '${r.cpu.porCiento!.round()}',
                      unidad: r.cpu.porCiento == null ? null : '%',
                      semantica: r.cpu.porCiento == null
                          ? 'Procesador sin datos'
                          : 'Procesador al ${r.cpu.porCiento!.round()} por ciento',
                      tono: tonoPorcentaje(r.cpu.porCiento),
                    ),
                  ),
                  Expanded(
                    child: _Medidor(
                      nombre: 'Memoria',
                      valor: r.memoria.porCiento,
                      // Como el prototipo: megabytes usados. Si el servidor
                      // no los informa, el porcentaje que sí tiene.
                      cifra: usadaMb != null
                          ? '$usadaMb'
                          : r.memoria.porCiento == null
                          ? '—'
                          : '${r.memoria.porCiento!.round()}',
                      unidad: usadaMb != null
                          ? 'MB'
                          : r.memoria.porCiento == null
                          ? null
                          : '%',
                      semantica: r.memoria.porCiento == null
                          ? 'Memoria sin datos'
                          : 'Memoria al ${r.memoria.porCiento!.round()} por ciento',
                      tono: tonoPorcentaje(r.memoria.porCiento),
                    ),
                  ),
                  Expanded(
                    child: _Medidor(
                      nombre: 'Disco',
                      valor: r.disco.porCiento,
                      // Usado sobre total ("12" "/30 GB"), que es lo que
                      // dice el prototipo; sin esos dos datos, el porcentaje.
                      cifra: usadoGb != null && totalGb != null
                          ? '${usadoGb.round()}'
                          : r.disco.porCiento == null
                          ? '—'
                          : '${r.disco.porCiento!.round()}',
                      unidad: usadoGb != null && totalGb != null
                          ? '/${totalGb.round()} GB'
                          : r.disco.porCiento == null
                          ? null
                          : '%',
                      semantica: r.disco.porCiento == null
                          ? 'Disco sin datos'
                          : 'Disco al ${r.disco.porCiento!.round()} por ciento',
                      tono: tonoPorcentaje(r.disco.porCiento),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 11),
        if (servicios.isEmpty)
          _EstadoVacio(
            icono: Icons.dns_outlined,
            titulo: 'No hay servicios disponibles',
            detalle: datos.faltan.contains('servicios')
                ? 'El servidor no pudo leer los servicios a tiempo.'
                : 'El servidor no devolvió la lista de servicios.',
            embebido: true,
          )
        else
          // Una sola tarjeta con una fila por servicio, no una tarjeta por
          // servicio: los seis caben en pantalla y el ojo recorre una lista.
          _Tarjeta(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Servicios',
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: _Pastilla(
                        estado: mal == 0 && sinDatos == 0 ? 'ok' : 'warn',
                        texto: _textoPastillaServicios(
                          mal,
                          sinDatos,
                          servicios.length,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                for (var i = 0; i < servicios.length; i++)
                  _ServicioAcordeon(
                    servicio: servicios[i],
                    primera: i == 0,
                    abrir: servicios[i].clave == servicioAbrir,
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Texto de la pastilla de Sistema. Un servicio "Sin datos" no se cuenta como
/// "necesita atención" (no se sabe si la necesita) ni como "bien".
String _textoPastillaServicios(int mal, int sinDatos, int total) {
  final partes = <String>[
    if (mal == 1) '1 necesita atención',
    if (mal > 1) '$mal necesitan atención',
    if (sinDatos == 1) '1 sin datos',
    if (sinDatos > 1) '$sinDatos sin datos',
  ];
  if (partes.isNotEmpty) return partes.join(' · ');
  return total == 6 ? 'Los seis, bien' : 'Todos, bien';
}

/// Colores de la línea de estado de una fila (`.fila-est`): el punto lleva el
/// color del estado; la palabra, el significado. "Operativo" y "En uso" van
/// en gris: si fueran verdes en cinco filas seguidas, el único ámbar de la
/// lista dejaría de ser el que destaca. Solo lo que no va bien se colorea.
({Color punto, Color palabra}) _coloresEstadoFila(Tono t, String estado) =>
    switch (estado) {
      'ok' => (punto: t.ok, palabra: t.text2),
      'warn' => (punto: t.warn, palabra: t.warnOn),
      'crit' => (punto: t.crit, palabra: t.critOn),
      // Libre / apagado: punto de pista y palabra apagada.
      'off' => (punto: t.line, palabra: t.text3),
      _ => (punto: t.text3, palabra: t.text3),
    };

/// Texto de estado de la fila de un escritorio. Sin retirar es exactamente el
/// que manda el servidor. Retirado es un hecho que se suma a los otros, no uno
/// que los tape: la fila dice todo lo que es cierto a la vez, separado por
/// ' · '. Va primero "Retirado" (es la condición de la cuenta y de ahí
/// cuelga lo demás), luego "en uso" y "congelado", en minúscula porque son
/// calificativos suyos. El servidor (`_estado_conexion`) pone Congelado antes
/// que nada y no deja que otro estado lo pise; aquí tampoco se pierde.
@visibleForTesting
String textoEstadoEscritorio(Conexion c) {
  if (!c.bloqueada) return c.estadoTexto;
  return [
    'Retirado',
    if (c.activa) 'en uso',
    if (c.congelado) 'congelado',
  ].join(' · ');
}

/// Fila de lista con acordeón (`.fila` del prototipo): cuadradito de 34 x 34
/// con radio 11, nombre de 14 px, y debajo punto + estado (+ subtítulo) en
/// 12 px; chevron a la derecha que gira 90° al abrir. Sin fondo propio: solo
/// la línea de 1 px que la separa de la anterior.
class _FilaLista extends StatelessWidget {
  final bool primera;
  final Widget inicial;
  final String titulo;
  final String estadoClave;
  final String estado;
  final String? subtitulo;
  final bool abierto;
  final VoidCallback onTap;
  final Widget? detalle;

  const _FilaLista({
    super.key,
    required this.primera,
    required this.inicial,
    required this.titulo,
    required this.estadoClave,
    required this.estado,
    required this.abierto,
    required this.onTap,
    this.subtitulo,
    this.detalle,
  });

  Widget _palabraEstado(({Color punto, Color palabra}) colores) => Text(
    estado,
    style: TextStyle(fontSize: 12, height: 1.2, color: colores.palabra),
  );

  /// Sitio mínimo (px) que debe quedarle al dueño junto al estado para que se
  /// lea algo más que unos puntos suspensivos.
  static const double _sitioMinimoDueno = 48;

  /// El estado, en una sola línea y a la escala de texto actual, deja menos de
  /// [_sitioMinimoDueno] al dueño en `ancho` (el de la línea del estado).
  bool _apilar(BuildContext context, double ancho) {
    final medida = TextPainter(
      text: TextSpan(text: estado, style: const TextStyle(fontSize: 12)),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final natural = medida.width;
    medida.dispose();
    // punto 6 + hueco 6 + estado + hueco 6 + dueño.
    return 6 + 6 + natural + 6 + _sitioMinimoDueno > ancho;
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<Tono>()!;
    final colores = _coloresEstadoFila(t, estadoClave);
    final sinAnimar = MediaQuery.disableAnimationsOf(context);
    final duracion = sinAnimar ? Duration.zero : Mov.acordeon;
    final duracionChevron = sinAnimar ? Duration.zero : Mov.barra;
    final linea = MediaQuery.textScalerOf(context).scale(12) * 1.2;
    return Container(
      decoration: primera
          ? null
          : BoxDecoration(
              border: Border(top: BorderSide(color: t.line)),
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            button: true,
            expanded: abierto,
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                onTap: onTap,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Row(
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: t.surface2,
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: IconTheme(
                            data: IconThemeData(size: 17, color: t.text2),
                            child: DefaultTextStyle.merge(
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: t.text2,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                              child: inicial,
                            ),
                          ),
                        ),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                titulo,
                                style: const TextStyle(
                                  fontSize: 14,
                                  height: 1.2,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const SizedBox(height: 3),
                              LayoutBuilder(
                                builder: (context, caja) {
                                  final punto = Container(
                                    width: 6,
                                    height: 6,
                                    margin: EdgeInsets.only(
                                      top: math.max(0.0, (linea - 6) / 2),
                                    ),
                                    decoration: BoxDecoration(
                                      color: colores.punto,
                                      shape: BoxShape.circle,
                                    ),
                                  );
                                  final quien = subtitulo == null
                                      ? null
                                      : Text(
                                          '· $subtitulo',
                                          style: TextStyle(
                                            fontSize: 12,
                                            height: 1.2,
                                            color: t.text3,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        );
                                  // Estado tan largo que el dueño se quedaría
                                  // sin sitio (o la fila se saldría): el dueño
                                  // baja a su propia línea, bajo el punto.
                                  if (quien != null &&
                                      _apilar(context, caja.maxWidth)) {
                                    return Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            punto,
                                            const SizedBox(width: 6),
                                            Flexible(
                                              child: _palabraEstado(colores),
                                            ),
                                          ],
                                        ),
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            left: 12,
                                          ),
                                          child: quien,
                                        ),
                                      ],
                                    );
                                  }
                                  return Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      punto,
                                      const SizedBox(width: 6),
                                      if (quien == null)
                                        Flexible(child: _palabraEstado(colores))
                                      else
                                        _palabraEstado(colores),
                                      if (quien != null) ...[
                                        const SizedBox(width: 6),
                                        Expanded(child: quien),
                                      ],
                                    ],
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 11),
                        AnimatedRotation(
                          turns: abierto ? 0.25 : 0,
                          duration: duracionChevron,
                          curve: curvaAr,
                          child: Icon(
                            Icons.chevron_right,
                            size: 20,
                            color: t.text3,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          AnimatedSize(
            duration: duracion,
            curve: curvaAr,
            alignment: Alignment.topCenter,
            child: abierto && detalle != null
                ? SizedBox(
                    width: double.infinity,
                    child: Padding(
                      // 45 = ancho del cuadradito (34) + el hueco (11).
                      padding: const EdgeInsets.fromLTRB(45, 2, 0, 14),
                      child: detalle,
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }
}

class _ServicioAcordeon extends StatefulWidget {
  final Servicio servicio;
  final bool abrir;
  final bool primera;
  const _ServicioAcordeon({
    required this.servicio,
    required this.abrir,
    this.primera = false,
  });

  @override
  State<_ServicioAcordeon> createState() => _ServicioAcordeonState();
}

class _ServicioAcordeonState extends State<_ServicioAcordeon> {
  final _clave = GlobalKey();
  late bool _abierto = widget.abrir;

  @override
  void initState() {
    super.initState();
    if (_abierto) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final context = _clave.currentContext;
        if (context != null) {
          Scrollable.ensureVisible(
            context,
            duration: Mov.de(context, Mov.acordeon),
            curve: curvaAr,
          );
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.servicio;
    return _FilaLista(
      key: _clave,
      primera: widget.primera,
      inicial: Icon(_iconoServicio(s.clave)),
      titulo: s.nombre,
      estadoClave: s.estado,
      estado: s.estadoTexto,
      abierto: _abierto,
      onTap: () => setState(() => _abierto = !_abierto),
      detalle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (s.descripcion.isNotEmpty)
            Text(
              s.descripcion,
              style: TextStyle(
                fontSize: 12.5,
                color: Theme.of(context).extension<Tono>()!.text2,
                height: 1.5,
              ),
            ),
          if (s.clave == 'ec2' && s.direccion.isNotEmpty)
            _Dato(etiqueta: 'Dirección interna', valor: s.direccion)
          else if (s.puerto.isNotEmpty)
            _Dato(etiqueta: 'Puerto', valor: s.puerto),
          if (s.uptime.isNotEmpty && s.clave != 'ec2')
            _Dato(etiqueta: 'Desde', valor: s.uptime),
          if (s.evento.isNotEmpty)
            _Dato(etiqueta: 'Último evento', valor: s.evento),
        ],
      ),
    );
  }
}

IconData _iconoServicio(String clave) => switch (clave) {
  'ec2' => Icons.cloud_outlined,
  'caddy' || 'nginx_proxy' => Icons.shield_outlined,
  'guacamole_web' || 'guacamole' => Icons.web_outlined,
  'guacd' => Icons.swap_horiz,
  'guacamole_db' || 'mariadb' => Icons.storage_outlined,
  'vnc' => Icons.desktop_windows_outlined,
  _ => Icons.settings_outlined,
};

class _Dato extends StatelessWidget {
  final String etiqueta;
  final String valor;
  const _Dato({required this.etiqueta, required this.valor});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<Tono>()!;
    final base = DefaultTextStyle.of(context).style;
    final estiloEtiqueta = base.merge(TextStyle(fontSize: 12, color: t.text3));
    final estiloValor = base.merge(
      const TextStyle(
        fontSize: 12.5,
        fontFeatures: [FontFeature.tabularFigures()],
      ),
    );
    final escala = MediaQuery.textScalerOf(context);
    double ancho(String texto, TextStyle estilo) => (TextPainter(
      text: TextSpan(text: texto, style: estilo),
      textScaler: escala,
      textDirection: Directionality.of(context),
      maxLines: 1,
    )..layout()).width;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: LayoutBuilder(
        builder: (context, caja) {
          // Si caben en una línea, el valor va al borde derecho; si no, bajo
          // la etiqueta y a la izquierda: partirlo a la derecha deja el borde
          // izquierdo en zigzag.
          final caben =
              ancho(etiqueta, estiloEtiqueta) +
                  12 +
                  ancho(valor, estiloValor) <=
              caja.maxWidth;
          final textoEtiqueta = Text(etiqueta, style: estiloEtiqueta);
          final textoValor = Text(valor, style: estiloValor);
          return caben
              ? Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [textoEtiqueta, textoValor],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    textoEtiqueta,
                    const SizedBox(height: 2),
                    textoValor,
                  ],
                );
        },
      ),
    );
  }
}

class _VistaEscritorios extends StatefulWidget {
  final EstadoAula datos;
  final Future<void> Function(String, Conexion) onAccion;
  const _VistaEscritorios({required this.datos, required this.onAccion});

  @override
  State<_VistaEscritorios> createState() => _VistaEscritoriosState();
}

class _VistaEscritoriosState extends State<_VistaEscritorios> {
  String _filtro = 'todos';

  @override
  Widget build(BuildContext context) {
    final sesiones = widget.datos.sesiones;
    final conexiones = sesiones.conexiones
        .where(
          (c) => switch (_filtro) {
            'uso' => c.activa && !c.congelado,
            'congelados' => c.congelado,
            'libres' => c.libre,
            _ => true,
          },
        )
        .toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(_margen, 4, _margen, 26),
      children: [
        _AvisoIncompleto(datos: widget.datos),
        _FilaFiltros(
          opciones: const [
            ('todos', 'Todos'),
            ('uso', 'En uso'),
            ('congelados', 'Congelados'),
            ('libres', 'Libres'),
          ],
          valor: _filtro,
          onCambiar: (v) => setState(() => _filtro = v),
        ),
        const SizedBox(height: 7),
        // Una sola tarjeta: el resumen es su primera línea y debajo van las
        // filas, separadas por una línea de 1 px y sin fondo propio.
        _Tarjeta(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                sesiones.resumenListado,
                style: const TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w500,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              if (sesiones.sinLeer)
                // El servidor no pudo leer las conexiones: no es "no hay".
                const _EstadoVacio(
                  icono: Icons.desktop_windows_outlined,
                  titulo: 'Sin datos de escritorios',
                  detalle:
                      'El servidor no pudo leer las conexiones. Vuelve a intentarlo en un momento.',
                )
              else if (sesiones.conexiones.isEmpty)
                // Lista vacía de verdad: no hay filtro que cambiar.
                _EstadoVacio(
                  icono: Icons.desktop_windows_outlined,
                  titulo: 'No hay escritorios configurados',
                  detalle: sesiones.activasReportadas > 0
                      ? 'El servidor informa de ${sesiones.activasReportadas} ${sesiones.activasReportadas == 1 ? 'sesión activa' : 'sesiones activas'}, pero no envió la lista de escritorios.'
                      : 'El servidor no ha enviado ningún escritorio.',
                )
              else if (conexiones.isEmpty)
                // Hay escritorios, pero ninguno cumple el filtro elegido.
                _EstadoVacio(
                  icono: Icons.filter_alt_off_outlined,
                  titulo: switch (_filtro) {
                    'congelados' => 'No hay escritorios congelados',
                    'uso' => 'No hay escritorios en uso',
                    'libres' => 'No hay escritorios libres',
                    _ => 'Ningún escritorio coincide con este filtro',
                  },
                  detalle: 'Prueba con otro filtro.',
                )
              else ...[
                const SizedBox(height: 3),
                _ListaEscritorios(
                  conexiones: conexiones,
                  onAccion: widget.onAccion,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// Las dos iniciales del cuadradito de un escritorio, sacadas del nombre de
/// la conexión: la inicial del tipo de usuario más su número
/// (`PC-Alumno-1` -> `A1`, `PC-Maestro-1` -> `M1`). Si el nombre no sigue ese
/// patrón, las dos primeras letras de lo que va después del primer guion.
/// Sin forma de sacar nada que distinga, devuelve null y la fila muestra el
/// icono de escritorio: nunca una letra inventada.
String? _inicialesEscritorio(String conexion) {
  final partes = conexion
      .split(RegExp(r'[-_\s]+'))
      .where((p) => p.isNotEmpty)
      .toList();
  if (partes.length < 2) return null;
  final tipo = partes[1];
  final letras = tipo.runes
      .map(String.fromCharCode)
      .where((c) => RegExp(r'\p{L}', unicode: true).hasMatch(c))
      .toList();
  if (letras.isEmpty) return null;
  // La última parte numérica, no la última a secas: `PC-Alumno-1 (observar)`
  // es la misma máquina que `PC-Alumno-1` y debe dar las mismas iniciales.
  final numero = partes.length >= 3
      ? partes.skip(2).where((p) => RegExp(r'^\d+$').hasMatch(p)).lastOrNull
      : null;
  if (numero != null) {
    final r = '${letras.first.toUpperCase()}$numero';
    return r.length > 3 ? r.substring(0, 3) : r;
  }
  if (letras.length < 2) return null;
  return '${letras[0]}${letras[1]}'.toUpperCase();
}

class _ListaEscritorios extends StatefulWidget {
  final List<Conexion> conexiones;
  final Future<void> Function(String, Conexion) onAccion;
  final bool sinLeer;
  const _ListaEscritorios({
    required this.conexiones,
    required this.onAccion,
    this.sinLeer = false,
  });

  @override
  State<_ListaEscritorios> createState() => _ListaEscritoriosState();
}

class _ListaEscritoriosState extends State<_ListaEscritorios> {
  String? _abierto;

  /// Acción en curso (`accion-conexion`). Mientras dura, el botón no admite
  /// otro toque: Retirar y Readmitir son peticiones reales y un doble toque
  /// las mandaría dos veces.
  String? _pendiente;

  Future<void> _ejecutar(String accion, Conexion c) async {
    if (_pendiente != null) return;
    setState(() => _pendiente = '$accion-${c.conexion}');
    try {
      await widget.onAccion(accion, c);
    } finally {
      if (mounted) setState(() => _pendiente = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<Tono>()!;
    if (widget.conexiones.isEmpty) {
      return Text(
        widget.sinLeer
            ? 'Sin datos de escritorios.'
            : 'No hay escritorios configurados.',
        style: TextStyle(color: t.text3),
      );
    }
    final lista = widget.conexiones;
    // Dos escritorios con las mismas iniciales no se distinguen: esos usan
    // el icono, como el prototipo cuando no hay dato.
    final iniciales = lista
        .map((c) => _inicialesEscritorio(c.conexion))
        .toList();
    // Misma máquina que una conexión anterior (dos máquinas no comparten
    // puerto VNC en el host): es su vista de solo mirar, lleva el ojo y no
    // cuenta para `repetidas`, o arrastraría a su gemela al icono genérico.
    final observadoras = {
      for (var i = 0; i < lista.length; i++)
        if (lista[i].puerto.isNotEmpty &&
            lista.take(i).any((o) => o.puerto == lista[i].puerto))
          i,
    };
    final repetidas = {
      for (var i = 0; i < iniciales.length; i++)
        if (iniciales[i] != null &&
            !observadoras.contains(i) &&
            [
                  for (var j = 0; j < iniciales.length; j++)
                    if (!observadoras.contains(j)) iniciales[j],
                ].where((o) => o == iniciales[i]).length >
                1)
          iniciales[i]!,
    };
    return Column(
      children: [
        for (var i = 0; i < lista.length; i++)
          _fila(
            context,
            lista[i],
            i == 0,
            observadoras.contains(i) ? null : iniciales[i],
            repetidas,
            observadora: observadoras.contains(i),
          ),
      ],
    );
  }

  Widget _fila(
    BuildContext context,
    Conexion c,
    bool primera,
    String? iniciales,
    Set<String> repetidas, {
    bool observadora = false,
  }) {
    final abierto = _abierto == c.conexion;
    final propietario = c.usuario ?? c.propietario;
    // Mismo vocabulario de color que el prototipo: en uso es "ok" (la
    // palabra va en gris), congelado ámbar, libre apagado.
    final clave = c.bloqueada
        ? 'warn'
        : c.congelado
        ? 'warn'
        : c.activa
        ? 'ok'
        : switch (c.estado) {
            'crit' => 'crit',
            'warn' => 'warn',
            'desconocido' => 'mute',
            _ => 'off',
          };
    final partesQuien = <String>[];
    if (c.activa || c.congelado) {
      if (propietario != null && propietario.isNotEmpty) {
        partesQuien.add(propietario);
      }
      if (c.desdeTexto.isNotEmpty) partesQuien.add(c.desdeTexto);
    }
    final quien = partesQuien.join(' · ');
    final usarIniciales = iniciales != null && !repetidas.contains(iniciales);
    return _FilaLista(
      key: ValueKey('fila-${c.conexion}'),
      primera: primera,
      inicial: usarIniciales
          ? Text(iniciales)
          : Icon(
              observadora
                  ? Icons.visibility_outlined
                  : Icons.desktop_windows_outlined,
            ),
      titulo: c.conexion,
      estadoClave: clave,
      // Retirar a medias deja la cuenta bloqueada con la sesión abierta: la
      // fila no puede callar que el alumno sigue dentro. Mismo tono 'warn'.
      estado: textoEstadoEscritorio(c),
      subtitulo: quien.isEmpty ? null : quien,
      abierto: abierto,
      onTap: () => setState(() => _abierto = abierto ? null : c.conexion),
      detalle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (c.desde != null) _Dato(etiqueta: 'Entrada', valor: c.desde!),
          if (c.puerto.isNotEmpty)
            _Dato(etiqueta: 'Puerto VNC', valor: c.puerto),
          // Solo en un escritorio libre y solo si el servidor la manda: sin
          // dato no hay fila, en vez de un guion que parezca una respuesta.
          if (!c.activa &&
              !c.congelado &&
              c.ultimaSesionTexto != null &&
              c.ultimaSesionTexto!.isNotEmpty)
            _Dato(etiqueta: 'Última sesión', valor: c.ultimaSesionTexto!),
          if (_acciones(c).isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: _acciones(c)
                  .map(
                    (a) => _BotonAccion(
                      key: Key('accion-${a.$1}-${c.conexion}'),
                      icono: a.$2,
                      texto: _pendiente == '${a.$1}-${c.conexion}'
                          ? 'Un momento…'
                          : a.$3,
                      peligro: a.$1 == 'expulsar',
                      onPressed: _pendiente == null
                          ? () => _ejecutar(a.$1, c)
                          : null,
                    ),
                  )
                  .toList(),
            ),
          ],
        ],
      ),
    );
  }

  /// Solo se pintan las acciones cuyo permiso tiene la sesión: un permiso
  /// que falta es un botón que no existe, no uno deshabilitado.
  List<(String, IconData, String)> _acciones(Conexion c) {
    final propio =
        c.propietario == ajustes.usuario || c.usuario == ajustes.usuario;
    if (ajustes.soloSuEscritorio) {
      if (propio && c.activa && !c.congelado) {
        return const [('observar', Icons.visibility_outlined, 'Observar')];
      }
      return const [];
    }
    final puedeObservar = ajustes.puede('escritorios.observar');
    final puedeCongelar = ajustes.puede('sesiones.congelar');
    final puedeDescongelar = ajustes.puede('sesiones.descongelar');
    final puedeExpulsar = ajustes.puede('sesiones.expulsar');
    // Readmitir solo existe donde hay algo que deshacer: cuenta bloqueada.
    final readmitir = c.bloqueada && ajustes.puede('sesiones.readmitir')
        ? const [('readmitir', Icons.person_add_alt_outlined, 'Readmitir')]
        : const <(String, IconData, String)>[];
    if (c.congelado) {
      return [
        if (puedeDescongelar) ('descongelar', Icons.play_arrow, 'Reanudar'),
        if (puedeExpulsar)
          ('expulsar', Icons.person_remove_outlined, 'Retirar'),
        ...readmitir,
      ];
    }
    if (c.activa) {
      return [
        if (puedeObservar) ('observar', Icons.visibility_outlined, 'Observar'),
        if (puedeCongelar) ('congelar', Icons.pause, 'Congelar'),
        if (puedeExpulsar)
          ('expulsar', Icons.person_remove_outlined, 'Retirar'),
        ...readmitir,
      ];
    }
    return readmitir;
  }
}

class _VistaActividad extends StatefulWidget {
  final Api api;
  final Future<void> Function(String) onSesionCaducada;
  const _VistaActividad({required this.api, required this.onSesionCaducada});

  @override
  State<_VistaActividad> createState() => _VistaActividadState();
}

class _VistaActividadState extends State<_VistaActividad> {
  String _filtro = 'todo';
  Actividad? _actividad;
  ApiError? _error;
  bool _cargando = true;
  bool _cargandoMas = false;

  /// Eventos que pide cada página. Es el mismo 50 de `Api.actividad`: sirve
  /// para avisar cuando una lista de exactamente ese largo pudo cortarse.
  static const _porPagina = 50;

  /// Cuenta las lecturas: si cambias de filtro rápido, la respuesta lenta del
  /// filtro anterior no debe pisar la del actual.
  int _lectura = 0;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  /// Pide la página siguiente con el cursor del servidor y la añade al final.
  Future<void> _cargarMas() async {
    final actual = _actividad;
    final desde = actual?.siguiente;
    if (actual == null || desde == null || _cargandoMas) return;
    final mia = ++_lectura;
    setState(() {
      _cargandoMas = true;
      _error = null;
    });
    try {
      final json = await widget.api.actividad(tipo: _filtro, desde: desde);
      if (!mounted || mia != _lectura) return;
      final mas = Actividad.fromJson(json);
      setState(() {
        _actividad = Actividad(
          eventos: [...actual.eventos, ...mas.eventos],
          siguiente: mas.siguiente,
          total: mas.total ?? actual.total,
        );
        _cargandoMas = false;
      });
    } on ApiError catch (e) {
      if (mia != _lectura) return;
      if (e.requiereNuevaSesion) {
        await widget.onSesionCaducada(
          'Tu sesión caducó. Inicia sesión de nuevo.',
        );
      } else if (mounted) {
        setState(() {
          _error = e;
          _cargandoMas = false;
        });
      }
    }
  }

  /// Cuántos eventos se ven de cuántos hay. Si el servidor no declara el
  /// total, no se inventa: se dice que son los más recientes. Nulo cuando la
  /// lista está completa y no hay nada que avisar.
  String? _pie(Actividad a) {
    final n = a.eventos.length;
    final total = a.total;
    if (total != null) {
      return n < total ? 'Se muestran $n de $total eventos.' : null;
    }
    if (a.siguiente != null || n >= _porPagina) {
      return 'Se muestran los $n eventos más recientes.';
    }
    return null;
  }

  Future<void> _cargar() async {
    final mia = ++_lectura;
    setState(() {
      _cargando = true;
      _cargandoMas = false;
      _error = null;
    });
    try {
      final json = await widget.api.actividad(tipo: _filtro);
      if (!mounted || mia != _lectura) return;
      setState(() {
        _actividad = Actividad.fromJson(json);
        _cargando = false;
      });
    } on ApiError catch (e) {
      if (mia != _lectura) return;
      if (e.requiereNuevaSesion) {
        await widget.onSesionCaducada(
          'Tu sesión caducó. Inicia sesión de nuevo.',
        );
      } else if (mounted) {
        setState(() {
          _error = e;
          _cargando = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_cargando && _actividad == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error?.codigo == 403 && _actividad == null) {
      return const _EstadoVacio(
        icono: Icons.lock_outline,
        titulo: 'La actividad es solo para maestros y administradores',
        detalle: 'Tu cuenta no tiene permiso para ver este historial.',
      );
    }
    if (_error != null && _actividad == null) {
      return _ErrorCompleto(error: _error!, onReintentar: _cargar);
    }
    final eventos = _actividad?.eventos ?? const <EventoActividad>[];
    final grupos = <String, List<EventoActividad>>{};
    for (final evento in eventos) {
      (grupos[_dia(evento.ts)] ??= []).add(evento);
    }
    return RefreshIndicator(
      onRefresh: _cargar,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(_margen, 4, _margen, 26),
        children: [
          _FilaFiltros(
            opciones: const [
              ('todo', 'Todo'),
              ('sesiones', 'Sesiones'),
              ('sistema', 'Sistema'),
              ('seguridad', 'Seguridad'),
            ],
            valor: _filtro,
            onCambiar: (v) {
              setState(() => _filtro = v);
              _cargar();
            },
          ),
          const SizedBox(height: 7),
          if (eventos.isEmpty)
            const _EstadoVacio(
              icono: Icons.history_toggle_off,
              titulo: 'No hay actividad para este filtro',
              detalle:
                  'Los eventos aparecerán cuando alguien use o administre el laboratorio.',
              embebido: true,
            )
          else
            for (final grupo in grupos.entries) ...[
              // `.dia`: 12 px sobre el fondo de pantalla, con 16 por encima
              // (2 el primero, que ya queda a 14 de los filtros) y 9 debajo.
              Padding(
                padding: EdgeInsets.fromLTRB(
                  2,
                  grupo.key == grupos.keys.first ? 2 : 16,
                  2,
                  9,
                ),
                child: Text(
                  grupo.key,
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).brightness == Brightness.dark
                        ? C.dText3
                        : C.textFondo,
                  ),
                ),
              ),
              // `.ev`: cada fila lleva 11 px arriba y abajo de la línea.
              _Tarjeta(
                padding: const EdgeInsets.symmetric(
                  horizontal: 17,
                  vertical: 28,
                ),
                child: Column(
                  children: [
                    for (var i = 0; i < grupo.value.length; i++) ...[
                      _EventoFila(evento: grupo.value[i]),
                      if (i != grupo.value.length - 1)
                        const Divider(height: 23),
                    ],
                  ],
                ),
              ),
            ],
          if (_actividad != null && eventos.isNotEmpty) ...[
            if (_pie(_actividad!) != null) ...[
              const SizedBox(height: 14),
              Center(
                child: Text(
                  _pie(_actividad!)!,
                  key: const Key('actividad-pie'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).extension<Tono>()!.text3,
                  ),
                ),
              ),
            ],
            if (_actividad!.siguiente != null) ...[
              const SizedBox(height: 8),
              Center(
                child: _BotonAccion(
                  key: const Key('actividad-ver-mas'),
                  icono: Icons.expand_more,
                  texto: _cargandoMas ? 'Cargando…' : 'Ver más',
                  onPressed: _cargandoMas ? null : _cargarMas,
                ),
              ),
            ],
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            _MensajeError(error: _error!),
          ],
        ],
      ),
    );
  }

  String _dia(DateTime? fecha) {
    if (fecha == null) return 'Sin fecha';
    final local = fecha.toLocal();
    final hoy = DateTime.now();
    final inicioHoy = DateTime(hoy.year, hoy.month, hoy.day);
    final inicio = DateTime(local.year, local.month, local.day);
    if (inicio == inicioHoy) return 'Hoy';
    if (inicio == inicioHoy.subtract(const Duration(days: 1))) return 'Ayer';
    return '${local.day.toString().padLeft(2, '0')}/${local.month.toString().padLeft(2, '0')}/${local.year}';
  }
}

class _EventoFila extends StatelessWidget {
  final EventoActividad evento;
  const _EventoFila({required this.evento});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<Tono>()!;
    final fecha = evento.ts?.toLocal();
    final hora = fecha == null
        ? '—'
        : '${fecha.hour.toString().padLeft(2, '0')}:${fecha.minute.toString().padLeft(2, '0')}';
    final detalle = [
      if (evento.quien.isNotEmpty) evento.quien,
      if (evento.objetivo.isNotEmpty) evento.objetivo,
      if (evento.motivo.isNotEmpty) evento.motivo,
    ].join(' · ');
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 42,
          child: Text(
            hora,
            style: TextStyle(
              fontSize: 11.5,
              color: t.text3,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
        const SizedBox(width: 11),
        Container(
          width: 7,
          height: 7,
          margin: const EdgeInsets.only(top: 5),
          decoration: BoxDecoration(
            color: _colorEvento(t, evento.tipo),
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _accionLegible(evento.accion),
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
              if (detalle.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(
                  detalle,
                  style: TextStyle(fontSize: 12, color: t.text2, height: 1.35),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Color _colorEvento(Tono t, String tipo) => switch (tipo) {
    'seguridad' => t.crit,
    'sistema' => t.warn,
    'sesiones' => t.brand,
    _ => t.text3,
  };

  String _accionLegible(String accion) {
    if (accion.isEmpty) return 'Evento';
    final texto = accion.replaceAll('_', ' ').trim();
    if (texto.isEmpty) return 'Evento';
    return '${texto[0].toUpperCase()}${texto.substring(1)}';
  }
}

/// Hora de un aviso: "10:32" si es de hoy, "30/11 10:32" si no.
String _cuandoAviso(DateTime fecha) {
  final local = fecha.toLocal();
  final hoy = DateTime.now();
  String dos(int n) => n.toString().padLeft(2, '0');
  final hora = '${dos(local.hour)}:${dos(local.minute)}';
  final esHoy =
      local.year == hoy.year &&
      local.month == hoy.month &&
      local.day == hoy.day;
  return esHoy ? hora : '${dos(local.day)}/${dos(local.month)} $hora';
}

/// Línea de tiempo de un aviso, solo con lo que el servidor mandó. Sin
/// `desde` (servidor anterior) devuelve null y se usa `desde_texto`, si lo hay.
String? _tiempoAviso(Alerta a, {bool corto = false}) {
  final desde = a.desde;
  if (desde == null) return null;
  if (a.resuelta) {
    final hasta = a.hasta;
    return hasta == null
        ? 'Empezó ${_cuandoAviso(desde)}'
        : 'Empezó ${_cuandoAviso(desde)} · Terminó ${_cuandoAviso(hasta)}';
  }
  final base = 'Desde ${_cuandoAviso(desde)}';
  if (!corto && a.reconocida && a.reconocidaPor.isNotEmpty) {
    return '$base · Reconocido por ${a.reconocidaPor}';
  }
  return base;
}

class _VistaAvisos extends StatefulWidget {
  final EstadoAula datos;
  final void Function([String?]) onServicio;

  /// Pide el historial de avisos resueltos. Null en pruebas sin servidor.
  final Future<HistorialAvisos> Function()? cargarResueltos;

  /// Reconoce un aviso. Es null para quien no puede (alumno): sin él no se
  /// dibuja ningún botón.
  final Future<void> Function(Alerta)? onReconocer;
  const _VistaAvisos({
    required this.datos,
    required this.onServicio,
    this.cargarResueltos,
    this.onReconocer,
  });

  @override
  State<_VistaAvisos> createState() => _VistaAvisosState();
}

class _VistaAvisosState extends State<_VistaAvisos> {
  String _filtro = 'abierta';
  HistorialAvisos? _historial;
  ApiError? _errorHistorial;
  bool _cargandoHistorial = false;
  int _lectura = 0;
  final Set<String> _reconociendo = {};

  bool get _necesitaHistorial => _filtro == 'resuelta' || _filtro == 'todas';

  /// Qué avisos están pendientes y en qué estado: si cambia, el historial de
  /// resueltos puede haber cambiado también (algo se acaba de resolver).
  static String _firma(EstadoAula d) =>
      d.alertas.map((a) => '${a.id}:${a.estado}').join('|');

  @override
  void didUpdateWidget(_VistaAvisos anterior) {
    super.didUpdateWidget(anterior);
    if (_necesitaHistorial && _firma(anterior.datos) != _firma(widget.datos)) {
      _cargarHistorial(silencioso: true);
    }
  }

  Future<void> _cargarHistorial({bool silencioso = false}) async {
    final cargar = widget.cargarResueltos;
    if (cargar == null) return;
    final mia = ++_lectura;
    if (!silencioso) {
      setState(() {
        _cargandoHistorial = true;
        _errorHistorial = null;
      });
    }
    try {
      final h = await cargar();
      if (!mounted || mia != _lectura) return;
      setState(() {
        _historial = h;
        _errorHistorial = null;
        _cargandoHistorial = false;
      });
    } on ApiError catch (e) {
      if (!mounted || mia != _lectura) return;
      setState(() {
        // Un servidor anterior no tiene la ruta (404): no hay historial, y
        // eso se comporta como hoy, con "No hay avisos resueltos".
        if (e.codigo == 404) {
          _historial = const HistorialAvisos();
          _errorHistorial = null;
        } else if (_historial == null) {
          _errorHistorial = e;
        }
        _cargandoHistorial = false;
      });
    }
  }

  Future<void> _reconocer(Alerta a) async {
    final reconocer = widget.onReconocer;
    if (reconocer == null || _reconociendo.contains(a.id)) return;
    setState(() => _reconociendo.add(a.id));
    try {
      await reconocer(a);
    } finally {
      if (mounted) setState(() => _reconociendo.remove(a.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<Tono>()!;
    final datos = widget.datos;
    final cuentan = datos.avisosQueCuentan;
    final informativos = datos.avisosInformativos;
    final reconocidos = datos.alertas.where((a) => a.reconocida).toList();
    final resueltos = _historial?.avisos ?? const <Alerta>[];

    final List<Alerta> lista = switch (_filtro) {
      'abierta' => cuentan,
      'reconocida' => reconocidos,
      'resuelta' => resueltos,
      _ => [...cuentan, ...reconocidos, ...informativos, ...resueltos],
    };
    final cargando =
        _necesitaHistorial && _cargandoHistorial && _historial == null;
    final falloHistorial = _necesitaHistorial && _errorHistorial != null;

    Widget tarjeta(Alerta a) => Padding(
      padding: const EdgeInsets.only(bottom: 11),
      child: _Tarjeta(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Con un filtro concreto la pastilla repetiría la palabra que ya está
            // seleccionada arriba: solo aporta cuando la lista mezcla estados.
            if (_filtro == 'todas') ...[
              Align(alignment: Alignment.centerRight, child: _pastillaAviso(a)),
              const SizedBox(height: 8),
            ],
            _AlertaContenido(alerta: a),
            if (widget.onReconocer != null && a.sePuedeReconocer) ...[
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: _BotonAccion(
                  key: Key('reconocer-aviso-${a.id}'),
                  icono: Icons.done,
                  texto: 'Reconocer',
                  onPressed: _reconociendo.contains(a.id)
                      ? null
                      : () => _reconocer(a),
                ),
              ),
            ],
            if (a.componente.isNotEmpty || a.servicio.isNotEmpty) ...[
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: () =>
                    widget.onServicio(a.servicio.isEmpty ? null : a.servicio),
                style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
                icon: const Icon(Icons.arrow_forward, size: 17),
                iconAlignment: IconAlignment.end,
                label: Text(
                  a.componente.isEmpty ? 'Ver el servicio' : a.componente,
                ),
              ),
            ],
          ],
        ),
      ),
    );

    final (iconoVacio, tituloVacio, detalleVacio) = switch (_filtro) {
      'abierta' => (
        Icons.check_circle_outline,
        'No hay avisos abiertos',
        'El laboratorio no necesita atención ahora.',
      ),
      'reconocida' => (
        Icons.notifications_none,
        'No hay avisos reconocidos',
        'Aquí aparece un aviso cuando alguien lo reconoce y el problema sigue.',
      ),
      'resuelta' => (
        Icons.notifications_none,
        'No hay avisos resueltos',
        'Cuando un problema se arregle, quedará aquí con su hora.',
      ),
      _ => (
        Icons.notifications_none,
        'No hay avisos registrados',
        'Cambia el filtro para consultar otros avisos.',
      ),
    };

    return ListView(
      padding: const EdgeInsets.fromLTRB(_margen, 4, _margen, 26),
      children: [
        _FilaFiltros(
          opciones: const [
            // Masculino: concuerdan con "aviso", que es la palabra que usa
            // toda la app, no con "alerta", que solo existe en el codigo. En
            // esta misma pantalla las pastillas dicen "Abierto" y "Resuelto".
            ('abierta', 'Abiertos'),
            ('reconocida', 'Reconocidos'),
            ('resuelta', 'Resueltos'),
            ('todas', 'Todos'),
          ],
          valor: _filtro,
          onCambiar: (v) {
            setState(() => _filtro = v);
            if (_necesitaHistorial) _cargarHistorial();
          },
        ),
        const SizedBox(height: 7),
        if (cargando)
          const Padding(
            padding: EdgeInsets.all(28),
            child: Center(child: CircularProgressIndicator()),
          )
        else ...[
          if (falloHistorial)
            _EstadoVacio(
              icono: Icons.cloud_off_outlined,
              titulo: 'No se pudo cargar el historial',
              detalle: _errorHistorial!.pista ?? _errorHistorial!.mensaje,
              embebido: true,
            ),
          if (lista.isEmpty && !falloHistorial)
            _EstadoVacio(
              icono: iconoVacio,
              titulo: tituloVacio,
              detalle: detalleVacio,
              embebido: true,
            )
          else
            ...lista.map(tarjeta),
          if (_filtro == 'abierta' && informativos.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
              child: Text(
                'Informativos · no cuentan en la barra',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: t.text3,
                ),
              ),
            ),
            ...informativos.map(tarjeta),
          ],
          if (_filtro == 'resuelta' && (_historial?.hayMas ?? false))
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                'Se muestran los ${resueltos.length} más recientes.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: t.text3),
              ),
            ),
        ],
      ],
    );
  }

  Widget _pastillaAviso(Alerta a) {
    if (a.resuelta) return const _Pastilla(estado: 'ok', texto: 'Resuelto');
    if (a.reconocida) {
      return const _Pastilla(estado: 'mute', texto: 'Reconocido');
    }
    if (a.cuenta) {
      return _Pastilla(
        estado: a.tono == 'crit' ? 'crit' : 'warn',
        texto: 'Abierto',
      );
    }
    return const _Pastilla(estado: 'mute', texto: 'Informativo');
  }
}

class PantallaCuenta extends StatefulWidget {
  final Future<void> Function() onCerrarSesion;
  const PantallaCuenta({super.key, required this.onCerrarSesion});

  @override
  State<PantallaCuenta> createState() => _PantallaCuentaState();
}

class _PantallaCuentaState extends State<PantallaCuenta> {
  late final TextEditingController _servidor = TextEditingController(
    text: ajustes.servidor,
  );
  late final TextEditingController _lambdaUrl = TextEditingController(
    text: ajustes.lambdaUrl,
  );
  bool _guardando = false;

  @override
  void dispose() {
    _servidor.dispose();
    _lambdaUrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<Tono>()!;
    return Scaffold(
      backgroundColor: _fondo(context),
      appBar: AppBar(title: const Text('Cuenta'), leading: const BackButton()),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(_margen, 4, _margen, 28),
        children: [
          _Tarjeta(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: t.brandSoft,
                    borderRadius: BorderRadius.circular(15),
                  ),
                  child: Icon(Icons.person_outline, size: 22, color: t.brandOn),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        ajustes.usuario.isEmpty ? 'Usuario' : ajustes.usuario,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _rolTitulo(ajustes.rol),
                        style: TextStyle(fontSize: 12, color: t.text3),
                      ),
                      const SizedBox(height: 9),
                      Text(
                        _permisoRol(ajustes.rol),
                        style: TextStyle(
                          fontSize: 12.5,
                          color: t.text2,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 11),
          if (ajustes.esSupabase &&
              ajustes.puede('infraestructura.consultar')) ...[
            _Tarjeta(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Control del servidor',
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'Dirección del control que enciende el laboratorio. Se valida con tu cuenta, no hace falta ningún token.',
                    style: TextStyle(fontSize: 12.5, color: t.text3),
                  ),
                  // Los mismos campos que el acceso: etiqueta encima, 50 de
                  // alto y borde de 1 px, no el campo flotante de Material.
                  _CampoAcceso(
                    controller: _lambdaUrl,
                    label: 'Dirección del control (Function URL)',
                    icon: Icons.link,
                    keyboardType: TextInputType.url,
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: _guardarControlServidor,
                      style: _estiloEnlace(context),
                      child: const Text('Guardar control'),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 11),
          ],
          _Tarjeta(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Apariencia',
                  style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w500),
                ),
                const SizedBox(height: 12),
                _SelectorSegmentado(
                  opciones: const [(false, 'Claro'), (true, 'Oscuro')],
                  valor: ajustes.oscuro,
                  onCambiar: (v) => ajustes.guardar(o: v),
                ),
              ],
            ),
          ),
          const SizedBox(height: 11),
          _Tarjeta(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Servidor',
                  style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w500),
                ),
                _CampoAcceso(
                  controller: _servidor,
                  label: 'Dirección',
                  icon: Icons.public,
                  keyboardType: TextInputType.url,
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: _guardando ? null : _guardarServidor,
                    style: _estiloEnlace(context),
                    child: Text(
                      _guardando ? 'Guardando…' : 'Guardar dirección',
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 11),
          _Tarjeta(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Avisarme cuando',
                  style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w500),
                ),
                // Solo quien puede pulsar Encender recibe este aviso. Un
                // interruptor para los demás sería un control que no hace nada.
                if (ajustes.esSupabase &&
                    ajustes.puede('infraestructura.encender') &&
                    ajustes.controlServidorConfigurado)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    // `.ajuste`: el título pesa 500 a 14 px y la explicación va a
                    // 12 px en gris.
                    title: const Text(
                      'El laboratorio esté disponible tras encenderlo',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    subtitle: Text(
                      'Llega aunque guardes el teléfono. Android te pedirá permiso la primera vez que pulses Encender.',
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.45,
                        color: t.text3,
                      ),
                    ),
                    value: ajustes.avisoEncendido,
                    onChanged: (v) async {
                      await ajustes.guardarAvisoEncendido(v);
                      if (mounted) setState(() {});
                    },
                  ),
                const SizedBox(height: 6),
                // Los avisos que todavía no existen se dicen en texto, no con
                // un interruptor que parezca activarlos.
                Text(
                  'Los avisos de servicios que necesiten atención y de accesos bloqueados llegarán más adelante.',
                  style: TextStyle(fontSize: 12.5, color: t.text2, height: 1.5),
                ),
              ],
            ),
          ),
          const SizedBox(height: 11),
          _Tarjeta(
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              minVerticalPadding: 0,
              leading: Icon(Icons.lock_outline, size: 20, color: t.text2),
              title: const Text(
                'Bloqueo por PIN y biometría',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
              ),
              subtitle: Text(
                ajustes.bloqueoActivo ? 'Activado' : 'Desactivado',
                style: TextStyle(fontSize: 12, color: t.text3),
              ),
              trailing: Icon(Icons.chevron_right, color: t.text3),
              onTap: _seguridad,
            ),
          ),
          const SizedBox(height: 11),
          // `.acc.suelta` dentro de su propia tarjeta: enlace rojo con
          // icono, sin contorno.
          _Tarjeta(
            padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: widget.onCerrarSesion,
                style: TextButton.styleFrom(
                  foregroundColor: t.crit,
                  iconColor: t.crit,
                  minimumSize: const Size(44, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  textStyle: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                  ),
                  shape: const StadiumBorder(),
                ),
                icon: const Icon(Icons.logout, size: 17),
                label: const Text('Cerrar sesión'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Enlace de texto de 13 px/500 en el color de enlace, como
  /// "¿No puedes entrar?" del acceso.
  ButtonStyle _estiloEnlace(BuildContext context) => TextButton.styleFrom(
    minimumSize: const Size(44, 44),
    foregroundColor: Theme.of(context).brightness == Brightness.dark
        ? C.dEnlace
        : C.enlace,
    textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
  );

  Future<void> _guardarServidor() async {
    if (_servidor.text.trim().isEmpty) return;
    setState(() => _guardando = true);
    await ajustes.guardar(s: _servidor.text);
    if (!mounted) return;
    setState(() => _guardando = false);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Dirección guardada. Se usará en la próxima conexión.'),
      ),
    );
  }

  Future<void> _guardarControlServidor() async {
    await ajustes.guardarControlServidor(url: _lambdaUrl.text);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Control del servidor guardado.')),
    );
  }

  Future<void> _seguridad() async {
    // Sin bloqueo se crea el PIN. Con bloqueo se abre la pantalla de
    // seguridad: ahi se cambia el PIN, se activa o apaga la biometria (las dos
    // cosas piden el PIN actual) y se desactiva el bloqueo.
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ajustes.bloqueoActivo
            ? const PantallaSeguridad()
            : const PantallaCrearPin(),
      ),
    );
    if (mounted) setState(() {});
  }

  String _rolTitulo(String rol) => switch (rol) {
    'admin' => 'Administrador del laboratorio',
    'maestro' => 'Maestro',
    'alumno' => 'Alumno',
    _ => 'Cuenta del laboratorio',
  };

  String _permisoRol(String rol) => switch (rol) {
    'admin' =>
      ajustes.puede('infraestructura.encender')
          ? 'Puede supervisar servicios, administrar escritorios y encender el servidor.'
          : 'Puede supervisar servicios y administrar escritorios según los permisos de tu cuenta.',
    'maestro' => 'Puede supervisar y administrar los escritorios de la clase.',
    'alumno' => 'Puede consultar el estado y abrir su escritorio asignado.',
    _ => 'Los permisos dependen de los grupos del portal.',
  };
}

class _ServidorApagado extends StatelessWidget {
  final bool encendiendo;
  final bool puedeEncender;
  final VoidCallback onEncender;

  /// Hay un servicio que avisará con el teléfono guardado.
  final bool conAviso;

  /// El usuario negó el permiso de notificaciones.
  final bool permisoDenegado;
  const _ServidorApagado({
    required this.encendiendo,
    required this.puedeEncender,
    required this.onEncender,
    this.conAviso = false,
    this.permisoDenegado = false,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<Tono>()!;
    return ListView(
      // Como las demás pantallas: la tarjeta arranca a 4 px de la barra, no a
      // 16 (que la dejaba 12 px más abajo que sus vecinas).
      padding: const EdgeInsets.fromLTRB(_margen, 4, _margen, 26),
      children: [
        _Tarjeta(
          // 26 arriba, 20 a los lados y 22 abajo: la tarjeta centrada del
          // prototipo.
          padding: const EdgeInsets.fromLTRB(20, 26, 20, 22),
          child: Column(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: t.surface2,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  encendiendo ? Icons.hourglass_top : Icons.power_settings_new,
                  size: 24,
                  color: t.text3,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                encendiendo
                    ? 'Encendiendo el servidor'
                    : 'El servidor está apagado',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w500,
                  letterSpacing: -0.36,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 7),
              Text(
                encendiendo
                    ? 'El laboratorio tarda entre uno y dos minutos en volver. ${conAviso
                          ? 'Puedes guardar el teléfono: te avisará cuando esté listo.'
                          : permisoDenegado
                          ? 'Sin permiso de notificaciones no puede avisarte con el teléfono guardado: deja esta pantalla abierta, se actualiza sola.'
                          : 'Deja esta pantalla abierta: se actualiza sola.'}'
                    // Sin permiso para encenderlo, la pantalla tiene que
                    // decir a quien pedirselo. Si no, es un callejon sin
                    // salida: ni dato que mirar ni accion que tomar.
                    : puedeEncender
                    ? 'Los datos en vivo no están disponibles. Los escritorios conservan su trabajo en el disco.'
                    : 'Los escritorios conservan su trabajo en el disco. Pídele al administrador que lo encienda.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13.5, color: t.text2, height: 1.5),
              ),
              if (encendiendo) ...[
                const SizedBox(height: 18),
                const LinearProgressIndicator(),
              ] else if (puedeEncender) ...[
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: Hundible(
                    child: FilledButton.icon(
                      // Con clave y no por tipo: FilledButton.icon construye
                      // _FilledButtonWithIcon, y find.byType(FilledButton) compara
                      // el runtimeType exacto, asi que no lo encuentra nunca.
                      key: const Key('encender'),
                      onPressed: onEncender,
                      // `.btn` con --ink: el primario de la app, ancho completo.
                      style: FilledButton.styleFrom(
                        backgroundColor: t.ink,
                        foregroundColor: t.sobreInk,
                        minimumSize: const Size.fromHeight(46),
                        shape: const StadiumBorder(),
                        textStyle: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      icon: const Icon(Icons.power_settings_new, size: 18),
                      label: const Text('Encender'),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _EstadoVacio extends StatelessWidget {
  final IconData icono;
  final String titulo;
  final String detalle;
  final bool embebido;
  const _EstadoVacio({
    required this.icono,
    required this.titulo,
    required this.detalle,
    this.embebido = false,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<Tono>()!;
    final contenido = Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icono, size: 38, color: t.text3),
          const SizedBox(height: 13),
          Text(
            titulo,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w500),
          ),
          const SizedBox(height: 7),
          Text(
            detalle,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: t.text2, height: 1.4),
          ),
        ],
      ),
    );
    return embebido
        ? _Tarjeta(padding: EdgeInsets.zero, child: contenido)
        : Center(child: contenido);
  }
}

class _ErrorCompleto extends StatelessWidget {
  final ApiError error;
  final Future<void> Function() onReintentar;
  const _ErrorCompleto({required this.error, required this.onReintentar});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<Tono>()!;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: Column(
          children: [
            Icon(Icons.cloud_off_outlined, size: 52, color: t.crit),
            const SizedBox(height: 16),
            Text(
              error.mensaje,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w500),
            ),
            if (error.pista != null) ...[
              const SizedBox(height: 8),
              Text(
                error.pista!,
                textAlign: TextAlign.center,
                style: TextStyle(color: t.text2, height: 1.4),
              ),
            ],
            const SizedBox(height: 20),
            Hundible(
              child: FilledButton(
                onPressed: onReintentar,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(160, 48),
                  shape: const StadiumBorder(),
                ),
                child: const Text('Reintentar'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SinConexion extends StatelessWidget {
  final DateTime? ultima;
  final String titulo;
  const _SinConexion({this.ultima, this.titulo = 'Sin conexión'});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<Tono>()!;
    final hora = ultima == null
        ? ''
        : ' Último dato: ${ultima!.toLocal().hour.toString().padLeft(2, '0')}:${ultima!.toLocal().minute.toString().padLeft(2, '0')}.';
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: t.warnSoft,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Icon(Icons.wifi_off, color: t.warnOn, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '$titulo. Se muestran los últimos datos.$hora',
                style: TextStyle(fontSize: 12.5, color: t.warnOn, height: 1.35),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MensajeError extends StatelessWidget {
  final ApiError error;
  const _MensajeError({required this.error});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<Tono>()!;
    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: t.critSoft,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              error.mensaje,
              style: TextStyle(color: t.critOn, fontWeight: FontWeight.w500),
            ),
            if (error.pista != null) ...[
              const SizedBox(height: 4),
              Text(
                error.pista!,
                style: TextStyle(fontSize: 12.5, color: t.critOn, height: 1.35),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MensajeInfo extends StatelessWidget {
  final String texto;
  const _MensajeInfo({required this.texto});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<Tono>()!;
    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: t.brandSoft,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(texto, style: TextStyle(color: t.brandOn, height: 1.35)),
      ),
    );
  }
}

Future<bool> _confirmar(
  BuildContext context,
  String titulo,
  String detalle,
  String accion, {
  bool peligro = false,
}) async {
  final t = Theme.of(context).extension<Tono>()!;
  return await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(titulo),
          content: Text(detalle, style: const TextStyle(height: 1.45)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            Hundible(
              child: FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                style: FilledButton.styleFrom(
                  backgroundColor: peligro ? t.crit : t.brand,
                  // En oscuro, blanco sobre estos fondos no se lee: 2.47:1
                  // sobre el rojo y 2.46:1 sobre el azul de marca. Cada uno
                  // tiene su propio texto oscuro medido.
                  foregroundColor:
                      Theme.of(context).brightness == Brightness.dark
                      ? (peligro
                            ? const Color(0xFF30100F) // 6.27:1 sobre #FF6B6B
                            : const Color(0xFF06252D)) // 6.50:1 sobre #00B4D8
                      : Colors.white,
                ),
                child: Text(accion),
              ),
            ),
          ],
        ),
      ) ??
      false;
}
