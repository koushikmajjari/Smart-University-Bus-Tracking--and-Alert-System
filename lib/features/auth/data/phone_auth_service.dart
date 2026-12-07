import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

class PhoneAuthService {
  PhoneAuthService({FirebaseAuth? firebaseAuth})
    : _firebaseAuth = firebaseAuth ?? FirebaseAuth.instance;

  final FirebaseAuth _firebaseAuth;

  Future<String> sendOtp({required String phoneNumber}) async {
    final completer = Completer<String>();

    try {
      // Remove spaces, brackets, hyphens, etc.
      final cleanedNumber = phoneNumber.replaceAll(RegExp(r'\D'), '');

      late final String formattedNumber;

      if (cleanedNumber.length == 10) {
        // Example:
        // 8074151458 -> +918074151458
        formattedNumber = '+91$cleanedNumber';
      } else if (cleanedNumber.startsWith('91') && cleanedNumber.length == 12) {
        // Example:
        // 918074151458 -> +918074151458
        formattedNumber = '+$cleanedNumber';
      } else {
        throw FirebaseAuthException(
          code: 'invalid-phone-number',
          message: 'Please enter a valid 10-digit Indian phone number.',
        );
      }

      debugPrint('========================================');
      debugPrint('Firebase Phone Authentication');
      debugPrint('Phone number: $formattedNumber');
      debugPrint('Starting OTP verification...');
      debugPrint('========================================');

      // IMPORTANT:
      // Do NOT await verifyPhoneNumber().
      //
      // Firebase calls codeSent() when the OTP is ready.
      // We wait for our Completer instead.
      _firebaseAuth.verifyPhoneNumber(
        phoneNumber: formattedNumber,

        verificationCompleted: (PhoneAuthCredential credential) async {
          debugPrint('Firebase: verificationCompleted');

          try {
            await _firebaseAuth.signInWithCredential(credential);

            debugPrint('Firebase: automatic verification successful');
          } on FirebaseAuthException catch (error) {
            debugPrint(
              'Firebase automatic verification error: '
              '${error.code} - ${error.message}',
            );
          }
        },

        verificationFailed: (FirebaseAuthException error) {
          debugPrint('========================================');
          debugPrint('Firebase: verificationFailed');
          debugPrint('Error code: ${error.code}');
          debugPrint('Error message: ${error.message}');
          debugPrint('========================================');

          if (!completer.isCompleted) {
            completer.completeError(error);
          }
        },

        codeSent: (String verificationId, int? resendToken) {
          debugPrint('========================================');
          debugPrint('Firebase: codeSent');
          debugPrint('OTP sent successfully');
          debugPrint('Verification ID received');
          debugPrint('========================================');

          if (!completer.isCompleted) {
            completer.complete(verificationId);
          }
        },

        codeAutoRetrievalTimeout: (String verificationId) {
          debugPrint('Firebase: codeAutoRetrievalTimeout');

          // Manual OTP entry can still use this verification ID.
          if (!completer.isCompleted) {
            completer.complete(verificationId);
          }
        },

        timeout: const Duration(seconds: 60),
      );

      // Wait until codeSent or verificationFailed.
      return await completer.future;
    } on FirebaseAuthException {
      rethrow;
    } catch (error) {
      debugPrint('Phone authentication error: $error');

      throw FirebaseAuthException(
        code: 'phone-auth-error',
        message: 'Unable to start phone verification.',
      );
    }
  }

  Future<UserCredential> verifyOtp({
    required String verificationId,
    required String otp,
  }) async {
    final trimmedOtp = otp.trim();

    if (trimmedOtp.length != 6) {
      throw FirebaseAuthException(
        code: 'invalid-verification-code',
        message: 'Please enter the 6-digit OTP.',
      );
    }

    try {
      debugPrint('========================================');
      debugPrint('Verifying OTP...');
      debugPrint('========================================');

      final credential = PhoneAuthProvider.credential(
        verificationId: verificationId,
        smsCode: trimmedOtp,
      );

      final userCredential = await _firebaseAuth.signInWithCredential(
        credential,
      );

      debugPrint('OTP verification successful.');
      debugPrint('Firebase UID: ${userCredential.user?.uid}');

      return userCredential;
    } on FirebaseAuthException catch (error) {
      debugPrint('========================================');
      debugPrint('OTP verification failed');
      debugPrint('Error code: ${error.code}');
      debugPrint('Error message: ${error.message}');
      debugPrint('========================================');

      rethrow;
    }
  }

  User? get currentUser => _firebaseAuth.currentUser;

  Future<void> signOut() async {
    await _firebaseAuth.signOut();
  }
}
