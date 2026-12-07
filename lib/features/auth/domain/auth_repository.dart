import 'user_model.dart';
import 'user_role.dart';

abstract class AuthRepository {
  Future<UserModel?> login({
    required UserRole role,
    required String identifier,
    required String password,
  });
}
