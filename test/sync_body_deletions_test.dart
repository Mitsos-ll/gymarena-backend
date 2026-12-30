import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import '../lib/src/app.dart';
import 'test_config.dart';

/// Suppression d'une pesée ou d'une mensuration : sans elle, le snapshot la
/// rendait à l'app, qui la remettait à chaque lancement.
void main() {
  late GymTrackBackend backend;
  late String token;

  Future<String> register(String name) async {
    final res = await backend.handler(Request(
      'POST',
      Uri.parse('http://localhost/auth/register'),
      body: jsonEncode({
        'email': '$name@example.com',
        'password': 'password123',
        'displayName': name,
      }),
      headers: {'Content-Type': 'application/json'},
    ));
    return (jsonDecode(await res.readAsString()) as Map)['accessToken'] as String;
  }

  setUp(() async {
    backend = GymTrackBackend(testConfig());
    token = await register('Suivi');
  });

  tearDown(() => backend.close());

  Future<Response> send(String method, String path, {Object? body, String? auth}) async {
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

  Map<String, Object?> weight(int localId, double kg) =>
      {'localId': localId, 'weightKg': kg, 'effectiveDate': '2026-12-0$localId'};
  Map<String, Object?> waist(int localId, double cm) => {
        'localId': localId,
        'measurementType': 'waist',
        'valueCm': cm,
        'measuredDate': '2026-12-0$localId',
      };

  // Les deux types suivent les mêmes règles : chaque test tourne pour les deux.
  final kinds = [
    (path: '/weight-history', key: 'weightHistory', entry: weight),
    (path: '/body-measurements', key: 'bodyMeasurements', entry: waist),
  ];

  for (final kind in kinds) {
    group(kind.path, () {
      Future<void> push(List<Map<String, Object?>> entries, {String? auth}) async {
        final res =
            await send('POST', '${kind.path}/batch', body: {'entries': entries}, auth: auth);
        expect(res.statusCode, 200);
      }

      Future<List<Object?>> idsInSnapshot({String? auth}) async {
        final res = await send('GET', '/me/snapshot', auth: auth);
        final snapshot = jsonDecode(await res.readAsString()) as Map<String, dynamic>;
        return [for (final e in snapshot[kind.key] as List) (e as Map)['localId']];
      }

      test('l\'entrée supprimée quitte le snapshot, les autres restent', () async {
        await push([kind.entry(1, 80), kind.entry(2, 81)]);

        expect((await send('DELETE', '${kind.path}/1')).statusCode, 204);

        expect(await idsInSnapshot(), [2]);
      });

      test('demande renvoyée ou entrée jamais reçue : acceptée sans rien changer', () async {
        await push([kind.entry(1, 80), kind.entry(2, 81)]);

        expect((await send('DELETE', '${kind.path}/1')).statusCode, 204);
        expect((await send('DELETE', '${kind.path}/1')).statusCode, 204);
        expect((await send('DELETE', '${kind.path}/99')).statusCode, 204);

        expect(await idsInSnapshot(), [2]);
      });

      test('même id local sur un autre compte : pas touché', () async {
        final other = await register('Autre');
        await push([kind.entry(1, 80)]);
        await push([kind.entry(1, 60)], auth: other);

        expect((await send('DELETE', '${kind.path}/1')).statusCode, 204);

        expect(await idsInSnapshot(), isEmpty);
        expect(await idsInSnapshot(auth: other), [1]);
      });

      test('sans connexion : refusé, rien n\'est supprimé', () async {
        await push([kind.entry(1, 80)]);

        expect((await send('DELETE', '${kind.path}/1', auth: 'invalide')).statusCode, 401);

        expect(await idsInSnapshot(), [1]);
      });
    });
  }

  test('supprimer une pesée laisse la mensuration du même id local', () async {
    await send('POST', '/weight-history/batch', body: {'entries': [weight(1, 80)]});
    await send('POST', '/body-measurements/batch', body: {'entries': [waist(1, 82)]});

    await send('DELETE', '/weight-history/1');

    expect(backend.database.raw.select('SELECT * FROM weight_history'), isEmpty);
    expect(backend.database.raw.select('SELECT * FROM body_measurements'), hasLength(1));
  });
}
