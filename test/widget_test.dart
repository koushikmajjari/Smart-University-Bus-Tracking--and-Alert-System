import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:smart_university_bus_tracking_app/features/auth/data/phone_auth_service.dart';
import 'package:smart_university_bus_tracking_app/features/auth/domain/auth_repository.dart';
import 'package:smart_university_bus_tracking_app/features/auth/domain/user_model.dart';
import 'package:smart_university_bus_tracking_app/features/auth/domain/user_role.dart';
import 'package:smart_university_bus_tracking_app/features/auth/presentation/login_screen.dart';

class FakeAuthRepository implements AuthRepository {
  @override
  Future<UserModel?> login({
    required UserRole role,
    required String identifier,
    required String password,
  }) async {
    return UserModel(
      id: 'test_user',
      name: role == UserRole.student ? 'Test Student' : 'Test Driver',
      email: identifier,
      role: role,
    );
  }
}

class FakePhoneAuthService extends PhoneAuthService {
  @override
  Future<String> sendOtp({required String phoneNumber}) async {
    return 'test-verification-id';
  }

  @override
  Future<UserCredential> verifyOtp({
    required String verificationId,
    required String otp,
  }) {
    throw UnimplementedError();
  }
}

void main() {
  testWidgets('Student login screen displays correctly', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: LoginScreen(
          selectedRole: UserRole.student,
          authRepository: FakeAuthRepository(),
          phoneAuthService: FakePhoneAuthService(),
        ),
      ),
    );

    expect(find.text('Smart University Bus'), findsOneWidget);
    expect(find.text('Student Login'), findsOneWidget);
    expect(find.text('College Email'), findsOneWidget);
    expect(find.text('Password'), findsOneWidget);
    expect(find.text('Sign In'), findsOneWidget);
  });

  testWidgets('Student email validation works', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: LoginScreen(
          selectedRole: UserRole.student,
          authRepository: FakeAuthRepository(),
          phoneAuthService: FakePhoneAuthService(),
        ),
      ),
    );

    await tester.tap(find.text('Sign In'));
    await tester.pump();

    expect(find.text('Please enter College Email'), findsOneWidget);
    expect(find.text('Please enter your password'), findsOneWidget);
  });

  testWidgets('Driver login screen displays correctly', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: LoginScreen(
          selectedRole: UserRole.driver,
          authRepository: FakeAuthRepository(),
          phoneAuthService: FakePhoneAuthService(),
        ),
      ),
    );

    expect(find.text('Driver Login'), findsOneWidget);
    expect(find.text('Phone Number'), findsOneWidget);
    expect(find.text('Send OTP'), findsOneWidget);
  });

  testWidgets('Driver phone validation works', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: LoginScreen(
          selectedRole: UserRole.driver,
          authRepository: FakeAuthRepository(),
          phoneAuthService: FakePhoneAuthService(),
        ),
      ),
    );

    await tester.tap(find.text('Send OTP'));
    await tester.pump();

    expect(find.text('Please enter Phone Number'), findsOneWidget);
  });

  testWidgets('Invalid student email is rejected', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: LoginScreen(
          selectedRole: UserRole.student,
          authRepository: FakeAuthRepository(),
          phoneAuthService: FakePhoneAuthService(),
        ),
      ),
    );

    await tester.enterText(
      find.byType(TextFormField).first,
      'student@gmail.com',
    );

    await tester.tap(find.text('Sign In'));
    await tester.pump();

    expect(
      find.text('Please use your college email (@mbu.asia)'),
      findsOneWidget,
    );
  });
}
