import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../services/supabase_service.dart';
import '../theme/theme_controller.dart';
import '../widgets/glass_widgets.dart';

class AuthScreen extends StatefulWidget {
  final ThemeController theme;
  final Future<void> Function() onAuthenticated;
  final VoidCallback? onContinueOffline;

  const AuthScreen({
    super.key,
    required this.theme,
    required this.onAuthenticated,
    this.onContinueOffline,
  });

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  bool _isSignUp = false;
  bool _loading = false;
  bool _obscurePassword = true;
  String? _error;
  String? _avatarPath;

  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  final _usernameCtrl = TextEditingController();

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passCtrl.dispose();
    _nameCtrl.dispose();
    _usernameCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickAvatar() async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 512,
        maxHeight: 512,
        imageQuality: 85,
      );
      if (picked != null && mounted) {
        setState(() => _avatarPath = picked.path);
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'No se pudo seleccionar la imagen: $e');
    }
  }

  Future<void> _submit() async {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final email = _emailCtrl.text.trim();
      final pass = _passCtrl.text;
      if (email.isEmpty || !email.contains('@')) {
        throw Exception('Ingresa un correo electrónico válido.');
      }

      if (_isSignUp) {
        await SupabaseService.instance.signUp(
          email: email,
          password: pass,
          username: _usernameCtrl.text.trim(),
          displayName: _nameCtrl.text.trim(),
          avatarFilePath: _avatarPath,
        );
      } else {
        await SupabaseService.instance.signIn(
          email: email,
          password: pass,
        );
      }

      await widget.onAuthenticated();
    } catch (e) {
      if (mounted) {
        final raw = e.toString().replaceAll('Exception: ', '');
        String friendly = raw;
        if (raw.toLowerCase().contains('invalid login credentials')) {
          friendly = 'Correo o contraseña incorrectos.';
        } else if (raw.toLowerCase().contains('already registered') ||
            raw.toLowerCase().contains('duplicate key')) {
          friendly = 'Ese correo o username ya está en uso.';
        }
        setState(() => _error = friendly);
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final accent = theme.effectiveAccent;
    final text = theme.effectiveText;
    final sub = theme.secondaryText;

    return Scaffold(
      backgroundColor: theme.effectiveBackground,
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              theme.effectiveSurface,
              theme.effectiveBackground,
            ],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: GlassContainer(
                  theme: theme,
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 56,
                        height: 56,
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: accent.withValues(alpha: 0.45)),
                        ),
                        child: Icon(LucideIcons.music, color: accent, size: 28),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        'Spohrdz',
                        style: TextStyle(
                          color: text,
                          fontSize: 26,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.5,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _isSignUp
                            ? 'Crea tu cuenta para sincronizar tu música y conectar con amigos.'
                            : 'Inicia sesión para sincronizar tu biblioteca en todos tus dispositivos.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: sub, fontSize: 13, height: 1.35),
                      ),
                      const SizedBox(height: 20),

                      // Toggle Login / SignUp
                      Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: text.withValues(alpha: 0.06),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: GestureDetector(
                                onTap: () => setState(() {
                                  _isSignUp = false;
                                  _error = null;
                                }),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(vertical: 10),
                                  decoration: BoxDecoration(
                                    color: !_isSignUp ? accent.withValues(alpha: 0.22) : Colors.transparent,
                                    borderRadius: BorderRadius.circular(9),
                                  ),
                                  child: Text(
                                    'Iniciar sesión',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: !_isSignUp ? text : sub,
                                      fontWeight: FontWeight.w600,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            Expanded(
                              child: GestureDetector(
                                onTap: () => setState(() {
                                  _isSignUp = true;
                                  _error = null;
                                }),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(vertical: 10),
                                  decoration: BoxDecoration(
                                    color: _isSignUp ? accent.withValues(alpha: 0.22) : Colors.transparent,
                                    borderRadius: BorderRadius.circular(9),
                                  ),
                                  child: Text(
                                    'Crear cuenta',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: _isSignUp ? text : sub,
                                      fontWeight: FontWeight.w600,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),

                      if (_isSignUp) ...[
                        GestureDetector(
                          onTap: _pickAvatar,
                          child: Stack(
                            alignment: Alignment.bottomRight,
                            children: [
                              CircleAvatar(
                                radius: 38,
                                backgroundColor: text.withValues(alpha: 0.08),
                                backgroundImage: _avatarPath != null
                                    ? FileImage(File(_avatarPath!))
                                    : null,
                                child: _avatarPath == null
                                    ? Icon(LucideIcons.user, color: sub, size: 32)
                                    : null,
                              ),
                              Container(
                                padding: const EdgeInsets.all(6),
                                decoration: BoxDecoration(
                                  color: accent,
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(LucideIcons.camera, color: Colors.black, size: 14),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Foto de perfil (opcional)',
                          style: TextStyle(color: sub, fontSize: 11.5),
                        ),
                        const SizedBox(height: 14),
                        _buildField(
                          controller: _nameCtrl,
                          hint: 'Tu nombre (ej: José)',
                          icon: LucideIcons.user,
                          text: text,
                          sub: sub,
                          accent: accent,
                        ),
                        const SizedBox(height: 12),
                        _buildField(
                          controller: _usernameCtrl,
                          hint: 'Username (ej: jose_music)',
                          icon: LucideIcons.atSign,
                          text: text,
                          sub: sub,
                          accent: accent,
                        ),
                        const SizedBox(height: 12),
                      ],

                      _buildField(
                        controller: _emailCtrl,
                        hint: 'Correo electrónico',
                        icon: LucideIcons.mail,
                        keyboardType: TextInputType.emailAddress,
                        text: text,
                        sub: sub,
                        accent: accent,
                      ),
                      const SizedBox(height: 12),
                      _buildField(
                        controller: _passCtrl,
                        hint: 'Contraseña',
                        icon: LucideIcons.lock,
                        obscure: _obscurePassword,
                        text: text,
                        sub: sub,
                        accent: accent,
                        suffix: IconButton(
                          icon: Icon(
                            _obscurePassword ? LucideIcons.eye : LucideIcons.eyeOff,
                            size: 18,
                            color: sub,
                          ),
                          onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
                        ),
                      ),

                      if (_error != null) ...[
                        const SizedBox(height: 12),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEF4444).withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: const Color(0xFFEF4444).withValues(alpha: 0.4),
                            ),
                          ),
                          child: Text(
                            _error!,
                            style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 12.5),
                          ),
                        ),
                      ],

                      const SizedBox(height: 18),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          onPressed: _loading ? null : _submit,
                          icon: _loading
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.black,
                                  ),
                                )
                              : Icon(
                                  _isSignUp ? LucideIcons.userPlus : LucideIcons.logIn,
                                  size: 18,
                                ),
                          label: Text(
                            _loading
                                ? 'Conectando...'
                                : (_isSignUp ? 'Crear cuenta y sincronizar' : 'Entrar'),
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: accent,
                            foregroundColor: Colors.black,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(13),
                            ),
                          ),
                        ),
                      ),

                      const SizedBox(height: 12),
                      Text(
                        'Tu biblioteca local existente se migrará automáticamente a tu cuenta y seguirá funcionando en modo offline.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: sub.withValues(alpha: 0.8), fontSize: 11.5),
                      ),

                      if (widget.onContinueOffline != null) ...[
                        const SizedBox(height: 10),
                        TextButton.icon(
                          onPressed: _loading ? null : widget.onContinueOffline,
                          icon: Icon(LucideIcons.wifiOff, size: 15, color: sub),
                          label: Text(
                            'Usar en modo offline por ahora',
                            style: TextStyle(color: sub, fontSize: 12.5),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildField({
    required TextEditingController controller,
    required String hint,
    required IconData icon,
    required Color text,
    required Color sub,
    required Color accent,
    TextInputType? keyboardType,
    bool obscure = false,
    Widget? suffix,
  }) {
    return TextField(
      controller: controller,
      keyboardType: keyboardType,
      obscureText: obscure,
      style: TextStyle(color: text, fontSize: 14),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(color: sub.withValues(alpha: 0.55), fontSize: 13.5),
        prefixIcon: Icon(icon, size: 18, color: sub),
        suffixIcon: suffix,
        filled: true,
        fillColor: text.withValues(alpha: 0.06),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: accent, width: 1.4),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      ),
    );
  }
}
