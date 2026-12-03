import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import '../lib/src/app.dart';
import 'test_config.dart';

/// L'origine d'une séance (séance de programme ou séance enregistrée) revient
/// dans le snapshot, par nom : sur un nouveau téléphone, les ids locaux des
/// programmes et des séances enregistrées ont changé, l'app relie la séance
/// restaurée à sa source par ces noms.
void main() {
  late GymTrackBackend backend;
  late String token;

  setUp(() async {
    backend = GymTrackBackend(testConfig());
    final res = await backend.handler(Request(
      'POST',
      Uri.parse('http://localhost/auth/register'),
      body: jsonEncode({
        'email': 'origin@example.com',
        'password': 'password123',
        'displayName': 'Origine',
      }),
      headers: {'Content-Type': 'application/json'},
    ));
    token = (jsonDecode(await res.readAsString()) as Map)['accessToken'] as String;
  });

  tearDown(() => backend.close());

  Future<Response> send(String method, String path, [Object? body]) async {
    return backend.handler(Request(
      method,
      Uri.parse('http://localhost$path'),
      body: body == null ? null : jsonEncode(body),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
    ));
  }

  Map<String, dynamic> workout(
    int localId, {
    String? program,
    String? programSession,
    String? template,
  }) =>
      {
        'localId': localId,
        'workoutDate': '2026-12-0$localId',
        'durationSeconds': 3600,
        if (program != null) 'programName': program,
        if (programSession != null) 'programSessionName': programSession,
        if (template != null) 'sessionTemplateName': template,
        'exercises': [
          {
            'exerciseNameSnapshot': 'Squat',
            'exerciseOrder': 1,
            'sets': [
              {'setNumber': 1, 'weightKg': 100, 'reps': 5, 'setType': 'normal'},
            ],
          },
        ],
      };

  Future<Map<int, Map<String, dynamic>>> snapshotWorkouts() async {
    final res = await send('GET', '/me/snapshot');
    expect(res.statusCode, 200);
    final body = jsonDecode(await res.readAsString()) as Map<String, dynamic>;
    return {
      for (final w in (body['workouts'] as List).cast<Map<String, dynamic>>())
        w['localId'] as int: w,
    };
  }

  test('nom du programme et de sa séance, nom de la séance enregistrée, rien pour une séance libre',
      () async {
    final res = await send('POST', '/workouts/batch', {
      'workouts': [
        workout(1, program: 'Push Pull Legs', programSession: 'Push'),
        workout(2, template: 'Jambes du mercredi'),
        workout(3),
      ],
    });
    expect(res.statusCode, 200);

    final workouts = await snapshotWorkouts();
    expect(workouts[1]!['programName'], 'Push Pull Legs');
    expect(workouts[1]!['programSessionName'], 'Push');
    expect(workouts[1]!['sessionTemplateName'], isNull);

    expect(workouts[2]!['programName'], isNull);
    expect(workouts[2]!['programSessionName'], isNull);
    expect(workouts[2]!['sessionTemplateName'], 'Jambes du mercredi');

    expect(workouts[3]!.containsKey('programName'), isTrue);
    expect(workouts[3]!['programName'], isNull);
    expect(workouts[3]!['programSessionName'], isNull);
    expect(workouts[3]!['sessionTemplateName'], isNull);
  });

  test('une séance renvoyée sans origine (restaurée libre) garde son origine dans le snapshot',
      () async {
    expect(
      (await send('POST', '/workouts', workout(1, program: 'Push Pull Legs', programSession: 'Push')))
          .statusCode,
      200,
    );
    expect((await send('POST', '/workouts', workout(2, template: 'Jambes'))).statusCode, 200);

    final res = await send('POST', '/workouts/batch', {
      'workouts': [workout(1), workout(2)],
    });
    expect(res.statusCode, 200);

    final workouts = await snapshotWorkouts();
    expect(workouts[1]!['programName'], 'Push Pull Legs');
    expect(workouts[1]!['programSessionName'], 'Push');
    expect(workouts[2]!['sessionTemplateName'], 'Jambes');
  });
}
