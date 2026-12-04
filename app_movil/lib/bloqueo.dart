// ============================================================================
// Bloqueo de la app: huella o rostro, con PIN como respaldo.
//
// COMO FUNCIONA DE VERDAD LA BIOMETRIA
// ------------------------------------
// La app NUNCA ve la huella ni la cara. Le pide al sistema operativo "valida a
// quien tenga este telefono en la mano" y recibe un si o un no. El dato
// biometrico se queda dentro del enclave seguro del chip, al que ninguna app
// tiene acceso. Por eso este fichero no guarda nada biometrico: solo un
// booleano que dice si hay que preguntar.
//
// POR QUE SIEMPRE HAY PIN
// -----------------------
// La huella falla: dedos mojados, pantalla rota, sensor sucio, o un telefono
// que directamente no tiene sensor. Si la biometria fuera el unico camino, un
// fallo del sensor dejaria al administrador fuera de su propio laboratorio.
// Por eso el PIN se define ANTES de ofrecer la huella, no despues. Es el mismo
// orden que usan las apps de banco, y por el mismo motivo.
//
// TRES INTENTOS Y ESPERA
// ----------------------
// Un PIN de 6 digitos se prueba entero en minutos si se deja teclear sin
// limite. Tras 3 fallos hay una espera que crece; no bloquea para siempre,
// porque dejar al dueno fuera de forma permanente por teclear mal es peor
// remedio que la enfermedad.
//
// El contador y la hora de espera se guardan en el telefono (LimitePin). Si
// vivieran solo en la pantalla, cerrar la app desde el gestor de tareas y
// volver a abrirla daria tres intentos nuevos sin espera, y el limite no
// limitaria nada.
// ============================================================================

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'movimiento.dart';
import 'nucleo.dart';

final _auth = LocalAuthentication();

/// Que puede ofrecer este telefono. Se consulta una vez y se recuerda: la
/// llamada cruza al codigo nativo y en pantallas que se repintan seguido se
/// notaria.
class Biometria {
  static bool? _disponible;
  static List<BiometricType> tipos = const [];

  /// Solo para pruebas: el sensor real no existe en el simulador de pruebas, y
  /// sin esto el camino de la biometria no se puede recorrer.
  @visibleForTesting
  static Future<bool> Function()? simularDisponible;
  @visibleForTesting
  static Future<(bool, String?)> Function(String motivo)? simularPedir;

  @visibleForTesting
  static void restablecer() {
    _disponible = null;
    tipos = const [];
    simularDisponible = null;
    simularPedir = null;
  }

  /// Recuerda si la persona quiere usar la biometria para entrar. Lo escribe
  /// aqui y no en Ajustes porque la clave 'biometrico' ya la lee Ajustes.cargar
  /// y este es el unico sitio que la cambia.
  static Future<void> guardarUso(bool valor) async {
    final p = await SharedPreferences.getInstance();
    ajustes.usarBiometrico = valor;
    await p.setBool('biometrico', valor);
  }

  static Future<bool> disponible() async {
    final falso = simularDisponible;
    if (falso != null) return falso();
    if (_disponible != null) return _disponible!;
    try {
      final soportado = await _auth.isDeviceSupported();
      final hay = await _auth.canCheckBiometrics;
      tipos = await _auth.getAvailableBiometrics();
      _disponible = soportado && hay && tipos.isNotEmpty;
    } catch (_) {
      _disponible = false;
    }
    return _disponible!;
  }

  /// Nombre en castellano de lo que el telefono realmente tiene, para no
  /// prometer "huella" en un telefono que solo hace reconocimiento facial.
  static String get nombre {
    if (tipos.contains(BiometricType.face)) return 'reconocimiento facial';
    if (tipos.contains(BiometricType.iris)) return 'lector de iris';
    if (tipos.contains(BiometricType.fingerprint) ||
        tipos.contains(BiometricType.strong)) {
      return 'huella';
    }
    return 'biometria';
  }

  static IconData get icono => tipos.contains(BiometricType.face)
      ? Icons.face_outlined
      : Icons.fingerprint;

  /// Devuelve true si el sistema valido a la persona.
  ///
  /// Los fallos se traducen a un texto util en vez de propagar la excepcion:
  /// "noBiometricsEnrolled" no le dice nada a nadie, "no tienes ninguna huella
  /// registrada en el telefono" si.
  static Future<(bool, String?)> pedir(String motivo) async {
    final falso = simularPedir;
    if (falso != null) return falso(motivo);
    try {
      final ok = await _auth.authenticate(
        localizedReason: motivo,
        biometricOnly: true,
        persistAcrossBackgrounding: true,
      );
      return (
        ok,
        ok ? null : 'No se reconoció. Intenta otra vez o usa tu PIN.',
      );
    } on LocalAuthException catch (e) {
      return (
        false,
        switch (e.code) {
          LocalAuthExceptionCode.noBiometricsEnrolled =>
            'No tienes ninguna huella ni rostro registrado en el teléfono.',
          LocalAuthExceptionCode.noBiometricHardware =>
            'Este teléfono no tiene sensor biométrico.',
          LocalAuthExceptionCode.biometricLockout =>
            'El teléfono bloqueó el sensor por demasiados intentos. Usa tu PIN.',
          LocalAuthExceptionCode.userCanceled =>
            null, // cancelar no es un error
          _ => 'No se pudo usar $nombre. Entra con tu PIN.',
        },
      );
    } catch (_) {
      return (false, 'No se pudo usar ${Biometria.nombre}. Entra con tu PIN.');
    }
  }
}

/// Columna que ocupa toda la pantalla cuando cabe y se desplaza cuando no.
///
/// A 320 px de ancho y texto al 130 % la cabecera mas cuatro filas de teclas
/// no caben en una pantalla baja; sin esto el teclado se salia por debajo y
/// quedaba fuera de alcance. Los Spacer solo funcionan con alto acotado, de
/// ahi el IntrinsicHeight dentro de un minimo igual al alto disponible.
Widget _columnaQueSeAjusta(List<Widget> hijos) {
  return LayoutBuilder(
    builder: (context, caja) => SingleChildScrollView(
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: caja.maxHeight),
        child: IntrinsicHeight(child: Column(children: hijos)),
      ),
    ),
  );
}

// ---------------------------------------------------------------- intentos

/// Intentos fallidos del PIN y espera que imponen, guardados en el telefono.
///
/// Viven en SharedPreferences junto a pin_sal y pin_hash: lo que se protege es
/// el mismo secreto. Se guardan en cada fallo y no al salir de la pantalla,
/// porque el caso que importa es justamente el de matar la app a mitad.
///
/// Lo comparten la pantalla de bloqueo y la que pide el PIN actual en Ajustes:
/// si esa segunda tuviera su propio contador, seria un sitio donde probar PIN
/// sin limite desde dentro de la app.
class LimitePin extends ChangeNotifier {
  static const intentosLibres = 3;
  static const _claveFallos = 'pin_fallos';
  static const _claveEspera = 'pin_espera_ms';

  int fallos = 0;
  DateTime? esperaHasta;

  /// Falso mientras se lee del telefono: el teclado no debe aceptar digitos
  /// antes de saber si hay una espera pendiente.
  bool cargado = false;

  Timer? _reloj;
  bool _cerrado = false;

  /// 15 s, 30 s, 60 s, 120 s... con techo de 5 minutos. Crece rapido pero
  /// nunca deja fuera para siempre.
  static Duration esperaTras(int fallos) {
    if (fallos < intentosLibres) return Duration.zero;
    final s = 15 * (1 << math.min(fallos - intentosLibres, 6));
    return Duration(seconds: s.clamp(15, 300));
  }

  bool get enEspera =>
      esperaHasta != null && DateTime.now().isBefore(esperaHasta!);

  int get segundosRestantes => esperaHasta == null
      ? 0
      : esperaHasta!.difference(DateTime.now()).inSeconds + 1;

  int get intentosRestantes =>
      (intentosLibres - fallos).clamp(0, intentosLibres);

  Future<void> cargar() async {
    try {
      final p = await SharedPreferences.getInstance();
      fallos = p.getInt(_claveFallos) ?? 0;
      final ms = p.getInt(_claveEspera);
      esperaHasta = ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
    } catch (_) {
      // Sin lectura no hay nada que aplicar: se empieza limpio, como antes.
      fallos = 0;
      esperaHasta = null;
    }
    cargado = true;
    _armarReloj();
    _avisar();
  }

  /// Anota un PIN incorrecto. El estado en memoria cambia al momento; lo que
  /// se espera es solo la escritura.
  Future<void> fallar() {
    fallos++;
    final espera = esperaTras(fallos);
    esperaHasta = espera == Duration.zero ? null : DateTime.now().add(espera);
    _armarReloj();
    _avisar();
    return _guardar();
  }

  /// Tras un desbloqueo correcto, por PIN o por biometria.
  Future<void> reiniciar() {
    fallos = 0;
    esperaHasta = null;
    _reloj?.cancel();
    _avisar();
    return _guardar();
  }

  /// Borra lo guardado sin necesitar una instancia: lo usa quien cambia o
  /// quita el PIN, porque los fallos del PIN anterior no cuentan contra el
  /// nuevo.
  static Future<void> borrar() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.remove(_claveFallos);
      await p.remove(_claveEspera);
    } catch (_) {}
  }

  Future<void> _guardar() async {
    try {
      final p = await SharedPreferences.getInstance();
      if (fallos == 0) {
        await p.remove(_claveFallos);
      } else {
        await p.setInt(_claveFallos, fallos);
      }
      if (esperaHasta == null) {
        await p.remove(_claveEspera);
      } else {
        await p.setInt(_claveEspera, esperaHasta!.millisecondsSinceEpoch);
      }
    } catch (_) {
      // Si el telefono no deja escribir, el limite sigue valiendo mientras la
      // pantalla viva; no hay nada mejor que hacer aqui.
    }
  }

  void _armarReloj() {
    _reloj?.cancel();
    if (!enEspera) return;
    _reloj = Timer.periodic(const Duration(seconds: 1), (t) {
      _avisar();
      if (!enEspera) t.cancel();
    });
  }

  void _avisar() {
    if (!_cerrado) notifyListeners();
  }

  @override
  void dispose() {
    _cerrado = true;
    _reloj?.cancel();
    super.dispose();
  }
}

/// Lo que comparten las pantallas que piden el PIN: teclear, borrar y
/// comprobar contra el limite de intentos.
abstract class _EntradaPinState<T extends StatefulWidget> extends State<T> {
  final limite = LimitePin();
  String pin = '';
  String? aviso;

  /// El PIN era el correcto.
  void alAcertar();

  @override
  void initState() {
    super.initState();
    limite.addListener(_repintar);
    limite.cargar();
  }

  @override
  void dispose() {
    limite.dispose();
    super.dispose();
  }

  void _repintar() {
    if (mounted) setState(() {});
  }

  bool get puedeTeclear => limite.cargado && !limite.enEspera;

  void teclear(String d) {
    if (!puedeTeclear || pin.length >= 6) return;
    HapticFeedback.selectionClick();
    setState(() {
      pin += d;
      aviso = null;
    });
    if (pin.length == 6) _comprobar();
  }

  void borrar() {
    if (pin.isEmpty) return;
    HapticFeedback.selectionClick();
    setState(() => pin = pin.substring(0, pin.length - 1));
  }

  void _comprobar() {
    if (ajustes.comprobarPin(pin)) {
      // No se espera a la escritura: entrar no debe depender de que el
      // telefono conteste rapido.
      limite.reiniciar();
      alAcertar();
      return;
    }
    HapticFeedback.heavyImpact();
    limite.fallar();
    setState(() {
      pin = '';
      if (limite.enEspera) {
        aviso = null;
      } else {
        final n = limite.intentosRestantes;
        aviso = n == 1
            ? 'PIN incorrecto. Te queda 1 intento.'
            : 'PIN incorrecto. Te quedan $n intentos.';
      }
    });
  }

  /// Aviso de espera o de PIN incorrecto; nada si no hay que decir nada.
  Widget? avisoPin(Tono t) {
    if (limite.enEspera) {
      return _Aviso(
        tono: 'warn',
        t: t,
        texto: 'Demasiados intentos. Espera ${limite.segundosRestantes} s.',
      );
    }
    if (aviso != null) return _Aviso(tono: 'crit', t: t, texto: aviso!);
    return null;
  }
}

// ---------------------------------------------------------------- desbloqueo

/// Pantalla que tapa la app hasta que la persona se identifica.
class PantallaBloqueo extends StatefulWidget {
  /// Se llama cuando la identificacion es correcta.
  final VoidCallback onEntrar;
  const PantallaBloqueo({super.key, required this.onEntrar});

  @override
  State<PantallaBloqueo> createState() => _PantallaBloqueoState();
}

class _PantallaBloqueoState extends _EntradaPinState<PantallaBloqueo> {
  bool _mostrandoPin = false;
  bool _hayBiometria = false;

  @override
  void initState() {
    super.initState();
    _arrancar();
  }

  @override
  void alAcertar() => widget.onEntrar();

  Future<void> _arrancar() async {
    _hayBiometria = await Biometria.disponible();
    if (!mounted) return;
    // Si hay biometria y esta activada, se lanza sola al abrir: es lo que hace
    // que la app se sienta como una app de banco y no como un formulario.
    if (_hayBiometria && ajustes.usarBiometrico) {
      _intentarBiometria();
    } else {
      setState(() => _mostrandoPin = true);
    }
  }

  Future<void> _intentarBiometria() async {
    final (ok, error) = await Biometria.pedir('Entra a Aula Remota');
    if (!mounted) return;
    if (ok) {
      limite.reiniciar();
      widget.onEntrar();
      return;
    }
    setState(() {
      _mostrandoPin = true;
      aviso = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<Tono>()!;
    final texto = Theme.of(context).textTheme.bodyLarge!.color;
    final conBiometria = _hayBiometria && ajustes.usarBiometrico;

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: _columnaQueSeAjusta([
            const Spacer(flex: 2),
            ExcludeSemantics(
              child: Container(
                width: 92,
                height: 92,
                decoration: BoxDecoration(
                  color: t.brandSoft,
                  borderRadius: BorderRadius.circular(30),
                ),
                child: Icon(
                  conBiometria ? Biometria.icono : Icons.lock_outline,
                  size: 44,
                  color: t.brand,
                ),
              ),
            ),
            const SizedBox(height: 24),
            Semantics(
              header: true,
              child: Text(
                'Confirma que eres tú',
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.8,
                  color: texto,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _mostrandoPin
                  ? 'Escribe tu PIN de 6 dígitos.'
                  : 'Usa tu ${Biometria.nombre} para entrar.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15, color: t.text2, height: 1.5),
            ),
            const SizedBox(height: 28),

            if (_mostrandoPin) ...[
              _Puntos(largo: pin.length, t: t),
              const SizedBox(height: 18),
              if (avisoPin(t) case final a?) a,
              const Spacer(),
              _Teclado(
                habilitado: puedeTeclear,
                onDigito: teclear,
                onBorrar: borrar,
                t: t,
              ),
              const SizedBox(height: 12),
              if (conBiometria)
                TextButton.icon(
                  onPressed: limite.enEspera ? null : _intentarBiometria,
                  icon: Icon(Biometria.icono, size: 20),
                  label: Text('Usar ${Biometria.nombre}'),
                  style: TextButton.styleFrom(foregroundColor: t.brand),
                ),
            ] else ...[
              const Spacer(),
              Hundible(
                child: FilledButton.icon(
                  onPressed: _intentarBiometria,
                  icon: Icon(Biometria.icono),
                  label: const Text('Validar con el dispositivo'),
                  style: FilledButton.styleFrom(
                    backgroundColor: t.brand,
                    minimumSize: const Size.fromHeight(54),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              TextButton(
                onPressed: () => setState(() => _mostrandoPin = true),
                style: TextButton.styleFrom(foregroundColor: t.brand),
                child: const Text('Usar PIN'),
              ),
            ],
            const SizedBox(height: 12),
          ]),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------ PIN actual

/// Pide el PIN actual antes de tocar la seguridad: cambiar el PIN o la
/// biometria. Devuelve true si se escribio bien y false si se salio sin
/// hacerlo.
///
/// Sin esto, quien coja el telefono ya desbloqueado y con la app abierta
/// podria cambiar el PIN sin conocerlo, y el bloqueo dejaria de proteger de
/// justo la persona de la que protege.
Future<bool> pedirPinActual(
  BuildContext context, {
  String detalle = 'Escribe tu PIN actual para continuar.',
}) async {
  final ok = await Navigator.of(context).push<bool>(
    MaterialPageRoute(builder: (_) => PantallaPedirPin(detalle: detalle)),
  );
  return ok ?? false;
}

class PantallaPedirPin extends StatefulWidget {
  final String detalle;
  const PantallaPedirPin({
    super.key,
    this.detalle = 'Escribe tu PIN actual para continuar.',
  });

  @override
  State<PantallaPedirPin> createState() => _PantallaPedirPinState();
}

class _PantallaPedirPinState extends _EntradaPinState<PantallaPedirPin> {
  @override
  void alAcertar() => Navigator.of(context).pop(true);

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<Tono>()!;
    final texto = Theme.of(context).textTheme.bodyLarge!.color;
    return Scaffold(
      appBar: AppBar(backgroundColor: Colors.transparent, elevation: 0),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: _columnaQueSeAjusta([
            const SizedBox(height: 10),
            Semantics(
              header: true,
              child: Text(
                'Escribe tu PIN',
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.8,
                  color: texto,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              widget.detalle,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15, color: t.text2, height: 1.5),
            ),
            const SizedBox(height: 28),
            _Puntos(largo: pin.length, t: t),
            const SizedBox(height: 18),
            if (avisoPin(t) case final a?) a,
            const Spacer(),
            _Teclado(
              habilitado: puedeTeclear,
              onDigito: teclear,
              onBorrar: borrar,
              t: t,
            ),
            const SizedBox(height: 24),
          ]),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------- seguridad

/// Ajustes del bloqueo cuando ya esta activado: usar o no la biometria,
/// cambiar el PIN y desactivar el bloqueo. Las dos primeras piden el PIN
/// actual; desactivar conserva la confirmacion que ya tenia.
class PantallaSeguridad extends StatefulWidget {
  const PantallaSeguridad({super.key});

  @override
  State<PantallaSeguridad> createState() => _PantallaSeguridadState();
}

class _PantallaSeguridadState extends State<PantallaSeguridad> {
  bool _hayBiometria = false;

  @override
  void initState() {
    super.initState();
    Biometria.disponible().then((v) {
      if (mounted) setState(() => _hayBiometria = v);
    });
  }

  Future<void> _cambiarBiometria(bool valor) async {
    final ok = await pedirPinActual(
      context,
      detalle: valor
          ? 'Escribe tu PIN para activar ${Biometria.nombre}.'
          : 'Escribe tu PIN para dejar de usar ${Biometria.nombre}.',
    );
    if (!ok || !mounted) return;
    await Biometria.guardarUso(valor);
    if (mounted) setState(() {});
  }

  Future<void> _cambiarPin() async {
    final ok = await pedirPinActual(
      context,
      detalle: 'Escribe tu PIN actual antes de elegir uno nuevo.',
    );
    if (!ok || !mounted) return;
    final nuevo = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => const PantallaCrearPin()));
    if (nuevo == true && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('PIN cambiado.')));
    }
  }

  Future<void> _desactivar() async {
    final quitar = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('¿Desactivar el bloqueo?'),
        content: const Text(
          'La app dejará de pedir PIN o biometría al volver del segundo plano.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(c).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(c).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(c).extension<Tono>()!.crit,
            ),
            child: const Text('Desactivar'),
          ),
        ],
      ),
    );
    if (quitar != true) return;
    await ajustes.quitarBloqueo();
    await LimitePin.borrar();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<Tono>()!;
    return Scaffold(
      appBar: AppBar(title: const Text('Bloqueo')),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        children: [
          SwitchListTile(
            key: const Key('ajuste-biometria'),
            title: Text('Usar ${Biometria.nombre}'),
            subtitle: Text(
              _hayBiometria
                  ? 'Si no la quieres, la app pide solo el PIN.'
                  : 'Este teléfono no tiene ${Biometria.nombre} lista para usar.',
              style: TextStyle(fontSize: 12.5, color: t.text3, height: 1.4),
            ),
            value: _hayBiometria && ajustes.usarBiometrico,
            onChanged: _hayBiometria ? _cambiarBiometria : null,
          ),
          ListTile(
            key: const Key('ajuste-cambiar-pin'),
            leading: const Icon(Icons.pin_outlined),
            title: const Text('Cambiar PIN'),
            subtitle: Text(
              'Te pedimos el actual y luego eliges uno nuevo.',
              style: TextStyle(fontSize: 12.5, color: t.text3, height: 1.4),
            ),
            trailing: Icon(Icons.chevron_right, color: t.text3),
            onTap: _cambiarPin,
          ),
          ListTile(
            key: const Key('ajuste-desactivar-bloqueo'),
            leading: Icon(Icons.lock_open_outlined, color: t.crit),
            title: Text(
              'Desactivar el bloqueo',
              style: TextStyle(color: t.crit),
            ),
            onTap: _desactivar,
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- crear PIN

/// Define el PIN por primera vez: se teclea, y luego se repite para confirmar.
///
/// La repeticion no es burocracia: un PIN mal tecleado una sola vez deja la app
/// inaccesible con un codigo que nadie conoce, y la unica salida seria
/// reinstalar y volver a configurar servidor y token.
class PantallaCrearPin extends StatefulWidget {
  const PantallaCrearPin({super.key});
  @override
  State<PantallaCrearPin> createState() => _PantallaCrearPinState();
}

class _PantallaCrearPinState extends State<PantallaCrearPin> {
  String _pin = '';
  String? _primero;
  String? _aviso;

  void _teclear(String d) {
    if (_pin.length >= 6) return;
    HapticFeedback.selectionClick();
    setState(() {
      _pin += d;
      _aviso = null;
    });
    if (_pin.length == 6) _siguiente();
  }

  void _borrar() {
    if (_pin.isEmpty) return;
    HapticFeedback.selectionClick();
    setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  Future<void> _siguiente() async {
    if (_primero == null) {
      // Cuatro digitos iguales o una escalera se adivinan a la primera mirando
      // el rastro de dedos en la pantalla.
      if (_esDebil(_pin)) {
        setState(() {
          _aviso = 'Ese PIN es muy fácil de adivinar. Prueba otro.';
          _pin = '';
        });
        return;
      }
      setState(() {
        _primero = _pin;
        _pin = '';
      });
      return;
    }
    if (_primero != _pin) {
      HapticFeedback.heavyImpact();
      setState(() {
        _aviso = 'No coincide con el primero. Empieza otra vez.';
        _primero = null;
        _pin = '';
      });
      return;
    }
    await ajustes.definirPin(_pin);
    await ajustes.guardar(bloqueo: true);
    // Los fallos del PIN anterior no cuentan contra el nuevo.
    await LimitePin.borrar();
    if (mounted) Navigator.of(context).pop(true);
  }

  static bool _esDebil(String p) {
    if (p.split('').toSet().length == 1) return true; // 111111
    var sube = true, baja = true;
    for (var i = 1; i < p.length; i++) {
      if (p.codeUnitAt(i) != p.codeUnitAt(i - 1) + 1) sube = false;
      if (p.codeUnitAt(i) != p.codeUnitAt(i - 1) - 1) baja = false;
    }
    return sube || baja; // 123456 / 654321
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<Tono>()!;
    final texto = Theme.of(context).textTheme.bodyLarge!.color;
    // En el segundo paso, atrás vuelve al primero (no abandona el flujo):
    // quien se equivocó al elegir el PIN quiere rehacerlo, no salir. Desde el
    // primer paso sí sale, y el bloqueo queda sin activar (no se ha guardado
    // nada hasta repetirlo bien).
    return PopScope(
      canPop: _primero == null,
      onPopInvokedWithResult: (salio, _) {
        if (salio) return;
        setState(() {
          _primero = null;
          _pin = '';
          _aviso = null;
        });
      },
      child: Scaffold(
        appBar: AppBar(backgroundColor: Colors.transparent, elevation: 0),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: _columnaQueSeAjusta([
              const SizedBox(height: 10),
              Text(
                _primero == null ? 'Elige un PIN' : 'Repítelo',
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.8,
                  color: texto,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _primero == null
                    ? 'Seis dígitos. Es tu respaldo si la huella falla.'
                    : 'Escríbelo otra vez para confirmar que no te equivocaste.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, color: t.text2, height: 1.5),
              ),
              const SizedBox(height: 28),
              _Puntos(largo: _pin.length, t: t),
              const SizedBox(height: 18),
              if (_aviso != null) _Aviso(tono: 'crit', t: t, texto: _aviso!),
              const Spacer(),
              _Teclado(
                habilitado: true,
                onDigito: _teclear,
                onBorrar: _borrar,
                t: t,
              ),
              const SizedBox(height: 24),
            ]),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- piezas

class _Puntos extends StatelessWidget {
  final int largo;
  final Tono t;
  const _Puntos({required this.largo, required this.t});
  @override
  Widget build(BuildContext context) {
    // Sin esto, con lector de pantalla el PIN se teclea a ciegas: los puntos
    // son decoracion y no dicen cuantos digitos hay escritos.
    return Semantics(
      label: '$largo de 6 dígitos',
      liveRegion: true,
      excludeSemantics: true,
      child: _puntos(context),
    );
  }

  Widget _puntos(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: List.generate(6, (i) {
        final lleno = i < largo;
        return AnimatedContainer(
          duration: Mov.de(context, Mov.pulsacion),
          curve: curvaAr,
          margin: const EdgeInsets.symmetric(horizontal: 7),
          width: lleno ? 15 : 13,
          height: lleno ? 15 : 13,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: lleno ? t.brand : t.surface2,
            border: lleno ? null : Border.all(color: t.line, width: 1.5),
          ),
        );
      }),
    );
  }
}

class _Aviso extends StatelessWidget {
  final String tono, texto;
  final Tono t;
  const _Aviso({required this.tono, required this.texto, required this.t});
  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: t.suaveporClave(tono),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(
          texto,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, height: 1.4, color: t.porClave(tono)),
        ),
      ),
    );
  }
}

/// Teclado propio y no el del sistema: el teclado numerico de Android ocupa
/// media pantalla, muestra sugerencias y deja el PIN a un portapapeles de
/// distancia. Con teclas grandes tambien se acierta sin mirar.
class _Teclado extends StatelessWidget {
  final bool habilitado;
  final void Function(String) onDigito;
  final VoidCallback onBorrar;
  final Tono t;
  const _Teclado({
    required this.habilitado,
    required this.onDigito,
    required this.onBorrar,
    required this.t,
  });

  @override
  Widget build(BuildContext context) {
    final texto = Theme.of(context).textTheme.bodyLarge!.color;
    Widget tecla(String d) => _Tecla(
      etiqueta: 'Dígito $d',
      onTap: habilitado ? () => onDigito(d) : null,
      t: t,
      hijo: Text(
        d,
        style: TextStyle(
          fontSize: 26,
          fontWeight: FontWeight.w600,
          color: habilitado ? texto : t.text3,
        ),
      ),
    );

    return Column(
      children: [
        for (final fila in [
          ['1', '2', '3'],
          ['4', '5', '6'],
          ['7', '8', '9'],
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: fila.map(tecla).toList(),
            ),
          ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            // Hueco para que el 0 quede centrado bajo el 8, como en cualquier
            // teclado numerico: mover el 0 rompe la memoria muscular.
            const SizedBox(width: 78, height: 62),
            tecla('0'),
            _Tecla(
              etiqueta: 'Borrar el último dígito',
              onTap: habilitado ? onBorrar : null,
              t: t,
              hijo: Icon(Icons.backspace_outlined, size: 22, color: t.text2),
            ),
          ],
        ),
      ],
    );
  }
}

class _Tecla extends StatelessWidget {
  final String etiqueta;
  final VoidCallback? onTap;
  final Widget hijo;
  final Tono t;
  const _Tecla({
    required this.etiqueta,
    required this.onTap,
    required this.hijo,
    required this.t,
  });
  @override
  Widget build(BuildContext context) {
    // La tecla de borrar es un icono pelado: TalkBack la anunciaria como
    // "boton" sin mas. Se excluye el contenido y se da el nombre y la accion
    // aqui, para que lo que se lea sea lo mismo en todas las teclas.
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: etiqueta,
      onTap: onTap,
      excludeSemantics: true,
      child: Hundible(
        activo: onTap != null,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(22),
            child: Container(
              width: 78,
              height: 62,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: t.surface2,
                borderRadius: BorderRadius.circular(22),
              ),
              child: hijo,
            ),
          ),
        ),
      ),
    );
  }
}
