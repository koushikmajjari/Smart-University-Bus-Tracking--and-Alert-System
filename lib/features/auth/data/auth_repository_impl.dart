import 'package:firebase_auth/firebase_auth.dart';

import '../domain/auth_repository.dart';
import '../domain/user_model.dart';
import '../domain/user_role.dart';

class AuthRepositoryImpl implements AuthRepository {
  final FirebaseAuth _firebaseAuth = FirebaseAuth.instance;

  @override
  Future<UserModel?> login({
    required UserRole role,
    required String identifier,
    required String password,
  }) async {
    try {
      if (role == UserRole.student) {
        final email = identifier.trim().toLowerCase();

        if (!email.endsWith('@mbu.asia')) {
          return null;
        }

        final credential = await _firebaseAuth.signInWithEmailAndPassword(
          email: email,
          password: password,
        );

        final firebaseUser = credential.user;

        if (firebaseUser == null) {
          return null;
        }

        return UserModel(
          id: firebaseUser.uid,
          name: firebaseUser.displayName ?? 'Student',
          email: firebaseUser.email ?? email,
          role: UserRole.student,
        );
      }

      return null;
    } on FirebaseAuthException {
      return null;
    }
  }
}
