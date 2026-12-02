import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import '../lib/src/app.dart';
import 'test_config.dart';

/// Planning des séances : envoyé en bloc par l'app (`PUT /me/planning`),
/// rendu par le snapshot pour le restaurer sur un nouveau téléphone.
void main() {
  late GymTrackBackend backend;
  late String token;

  setUp(() async {
    backend = GymTrackBackend(testConfig());
    final res = await backend.handler(Request(
      'POST',
      Uri.parse('http://localhost/auth/register'),
      body: jsonEncode({
        'email': 'planning@example.com',
        'password': 'password123',
        'displayName': 'Planning',
      }),
      headers: {'Content-Type': 'application/json'},
    ));
    token = (jsonDecode(await res.readAsString()) as Map)['accessToken'] as String;
  });

  tearDown(() => backend.close());

  Future<Response> send(String method, String path, [Object? body, String? auth]) async {
    return backend.handler(Request(
      method,
      Uri.parse('http://localhost$path'),
      body: body == null ? null : jsonEncode(body),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer ${auth ?? token}',
      },
    ));
  }

  Future<List<dynamic>> plannedInSnapshot() async {
    final res = await send('GET', '/me/snapshot');
    expect(res.statusCode, 200);
    final snapshot = jsonDecode(await res.readAsString()) as Map<String, dynamic>;
    return snapshot['plannedSessions'] as List<dynamic>;
  }

  const push = {
    'date': '2026-12-07',
    'time': null,
    'name': 'Push',
    'programCode': 'push_pull_legs',
    'programName': 'Push Pull Legs',
    'programSessionName': 'Push',
    'programSessionOrder': 0,
  };
  const legs = {
    'date': '2026-12-09',
    'time': '07:30',
    'name': 'Jambes du mercredi',
    'sessionTemplateName': 'Jambes du mercredi',
  };

  test('le planning envoyé revient dans le snapshot, par date', () async {
    final res = await send('PUT', '/me/planning', {
      'sessions': [legs, push],
    });
    expect(res.statusCode, 200);

    final planned = await plannedInSnapshot();
    expect(planned, hasLength(2));
    expect(planned[0], {
      'date': '2026-12-07',
      'time': null,
      'name': 'Push',
      'sessionTemplateName': null,
      'programCode': 'push_pull_legs',
      'programName': 'Push Pull Legs',
      'programSessionName': 'Push',
      'programSessionOrder': 0,
    });
    expect(planned[1]['time'], '07:30');
    expect(planned[1]['sessionTemplateName'], 'Jambes du mercredi');
    expect(planned[1]['programSessionName'], isNull);
  });

  test('un nouvel envoi remplace tout le planning, une liste vide le vide', () async {
    await send('PUT', '/me/planning', {
      'sessions': [legs, push],
    });
    await send('PUT', '/me/planning', {
      'sessions': [push],
    });
    expect((await plannedInSnapshot()).single['name'], 'Push');

    await send('PUT', '/me/planning', {'sessions': []});
    expect(await plannedInSnapshot(), isEmpty);
  });

  test('refuse une séance mal formée sans rien changer', () async {
    await send('PUT', '/me/planning', {
      'sessions': [push],
    });
    for (final bad in [
      {...push, 'date': '07/12/2026'},
      {...push, 'time': '25:00'},
      {...push, 'name': ' '},
      {'date': '2026-12-07', 'name': 'Sans source'},
    ]) {
      final res = await send('PUT', '/me/planning', {
        'sessions': [bad],
      });
      expect(res.statusCode, 400, reason: '$bad');
    }
    expect((await send('PUT', '/me/planning', {'sessions': 'non'})).statusCode, 400);
    expect((await plannedInSnapshot()).single['name'], 'Push');
  });

  test('chaque compte ne voit que son planning', () async {
    await send('PUT', '/me/planning', {
      'sessions': [push],
    });
    final other = await backend.handler(Request(
      'POST',
      Uri.parse('http://localhost/auth/register'),
      body: jsonEncode({
        'email': 'other-planning@example.com',
        'password': 'password123',
        'displayName': 'Autre',
      }),
      headers: {'Content-Type': 'application/json'},
    ));
    final otherToken = (jsonDecode(await other.readAsString()) as Map)['accessToken'] as String;
    final res = await send('GET', '/me/snapshot', null, otherToken);
    final snapshot = jsonDecode(await res.readAsString()) as Map<String, dynamic>;
    expect(snapshot['plannedSessions'], isEmpty);
  });

  test('supprimer le compte efface son planning', () async {
    await send('PUT', '/me/planning', {
      'sessions': [push],
    });
    expect(backend.database.raw.select('SELECT * FROM planned_sessions'), hasLength(1));
    expect((await send('DELETE', '/me')).statusCode, 200);
    expect(backend.database.raw.select('SELECT * FROM planned_sessions'), isEmpty);
  });

  test('sans connexion : refusé', () async {
    final res = await send('PUT', '/me/planning', {'sessions': []}, 'invalide');
    expect(res.statusCode, 401);
  });
}
