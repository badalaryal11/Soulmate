import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../core/di/service_locator.dart';
import 'create_profile_screen.dart';
import 'login_screen.dart';

class EmailVerificationScreen extends StatefulWidget {
  final bool emailJustSent;
  final int resendCooldownSeconds;

  const EmailVerificationScreen({
    super.key,
    this.emailJustSent = false,
    this.resendCooldownSeconds = 60,
  });

  @override
  State<EmailVerificationScreen> createState() =>
      _EmailVerificationScreenState();
}

class _EmailVerificationScreenState extends State<EmailVerificationScreen> {
  bool _isEmailVerified = false;
  Timer? _pollTimer;
  Timer? _cooldownTimer;
  bool _isResending = false;
  int _cooldownRemaining = 0;

  @override
  void initState() {
    super.initState();
    final user = ServiceLocator.authRepository.currentUser;
    _isEmailVerified = user?.emailVerified ?? false;

    if (!_isEmailVerified) {
      if (widget.emailJustSent && widget.resendCooldownSeconds > 0) {
        _startCooldown(widget.resendCooldownSeconds);
      }
      // Poll every 3 seconds
      _pollTimer = Timer.periodic(
        const Duration(seconds: 3),
        (_) => _checkEmailVerified(),
      );
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _navigateToNextScreen();
      });
    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _cooldownTimer?.cancel();
    super.dispose();
  }

  void _startCooldown(int seconds) {
    _cooldownTimer?.cancel();
    setState(() => _cooldownRemaining = seconds);
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_cooldownRemaining <= 1) {
        timer.cancel();
        setState(() => _cooldownRemaining = 0);
      } else {
        setState(() => _cooldownRemaining--);
      }
    });
  }

  Future<void> _checkEmailVerified() async {
    final user = ServiceLocator.authRepository.currentUser;
    if (user != null) {
      await user.reload();
      if (!mounted) return;
      if (user.emailVerified) {
        _pollTimer?.cancel();
        setState(() {
          _isEmailVerified = true;
        });
        _navigateToNextScreen();
      }
    }
  }

  void _navigateToNextScreen() {
    if (!mounted) return;
    final user = ServiceLocator.authRepository.currentUser;
    if (user != null) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (context) => CreateProfileScreen(firebaseUser: user),
        ),
      );
    }
  }

  Future<void> _resendVerificationEmail() async {
    if (_isResending || _cooldownRemaining > 0) return;

    setState(() => _isResending = true);
    try {
      await ServiceLocator.authRepository.sendEmailVerification();
      if (!mounted) return;
      _startCooldown(widget.resendCooldownSeconds);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Verification email sent! Check your inbox.'),
        ),
      );
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;
      final message = e.code == 'too-many-requests'
          ? (e.message ?? 'Please wait a moment before requesting another email.')
          : (e.message ?? 'Could not send verification email.');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: ${e.toString()}')),
      );
    } finally {
      if (mounted) {
        setState(() => _isResending = false);
      }
    }
  }

  Future<void> _cancelAndLogout() async {
    _pollTimer?.cancel();
    _cooldownTimer?.cancel();
    await ServiceLocator.signOutUseCase.call();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (context) => const LoginScreen()),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final userEmail =
        ServiceLocator.authRepository.currentUser?.email ?? 'your email';
    final isButtonDisabled = _isResending || _cooldownRemaining > 0;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          'Verify Email',
          style: GoogleFonts.poppins(fontWeight: FontWeight.bold),
        ),
        automaticallyImplyLeading: false,
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: const Color(0xFFFE3C72).withValues(alpha: 0.1),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.mark_email_unread_outlined,
                  size: 80,
                  color: Color(0xFFFE3C72),
                ),
              ),
              const SizedBox(height: 32),
              Text(
                'Verify your email address',
                style: GoogleFonts.poppins(
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              Text(
                'We sent a verification email to $userEmail. '
                'Please check your inbox (or Promotions/Spam folder if it has not arrived yet) and click the link to verify your account.',
                style: GoogleFonts.poppins(
                  fontSize: 15,
                  color: isDark ? Colors.white70 : Colors.grey[700],
                  height: 1.5,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 32),
              const CircularProgressIndicator(
                valueColor: AlwaysStoppedAnimation<Color>(Color(0xFFFE3C72)),
              ),
              const SizedBox(height: 24),
              Text(
                'Waiting for verification...',
                style: GoogleFonts.poppins(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: const Color(0xFFFE3C72),
                ),
              ),
              const SizedBox(height: 48),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton(
                  onPressed: isButtonDisabled ? null : _resendVerificationEmail,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFFE3C72),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: _isResending
                      ? const SizedBox(
                          height: 24,
                          width: 24,
                          child: CircularProgressIndicator(
                            color: Colors.white,
                            strokeWidth: 2,
                          ),
                        )
                      : Text(
                          _cooldownRemaining > 0
                              ? 'Resend Email (${_cooldownRemaining}s)'
                              : 'Resend Email',
                          style: GoogleFonts.poppins(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                ),
              ),
              const SizedBox(height: 16),
              TextButton(
                onPressed: _cancelAndLogout,
                child: Text(
                  'Cancel & Log Out',
                  style: GoogleFonts.poppins(
                    fontSize: 16,
                    color: isDark ? Colors.white60 : Colors.grey[600],
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
            ),
          ),
        ),
      ),
    );
  }
}
