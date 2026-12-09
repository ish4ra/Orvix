import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:orvix/services/catalog_service.dart';

void main() {
  test('popular movies use the live IMDb most-popular chart', () async {
    final client = MockClient((request) async {
      if (request.url.toString() == 'https://caching.graphql.imdb.com/') {
        final payload = jsonDecode(request.body) as Map<String, dynamic>;
        final query = payload['query'].toString();
        expect(query, contains('MOST_POPULAR_MOVIES'));
        expect(query, isNot(contains('TOP_RATED_MOVIES')));
        return http.Response(
          jsonEncode({
            'data': {
              'chartTitles': {
                'edges': [
                  {
                    'node': {
                      'id': 'tt1234567',
                      'titleText': {'text': 'Popular Test'},
                      'primaryImage': {
                        'url': 'https://example.invalid/popular.jpg',
                      },
                      'releaseYear': {'year': 2026},
                      'ratingsSummary': {
                        'aggregateRating': 7.8,
                        'voteCount': 1000,
                      },
                      'runtime': {'seconds': 7200},
                    },
                  },
                ],
              },
            },
          }),
          200,
        );
      }
      return http.Response('not found', 404);
    });

    final catalog = CatalogService(client: client);
    addTearDown(catalog.dispose);

    final results = await catalog.popularMovies(limit: 10);
    expect(results, hasLength(1));
    expect(results.first.title, 'Popular Test');
    expect(results.first.year, '2026');
    expect(results.first.rating, 7.8);
  });

  group('IMDb chart fallback to the Cinemeta catalog', () {
    const imdbUrl = 'https://caching.graphql.imdb.com/';
    const cinemetaPopularMovies =
        'https://v3-cinemeta.strem.io/catalog/movie/top.json';

    http.Response cinemetaCatalog() {
      return http.Response(
        jsonEncode({
          'metas': [
            {'id': 'tt7654321', 'name': 'Fallback Test'},
          ],
        }),
        200,
      );
    }

    // Each case records the requests it saw, so a test also proves how many
    // times the fallback catalog was asked.
    CatalogService catalogWith(
      List<String> requests,
      Future<http.Response> Function(http.Request request) handler,
    ) {
      final catalog = CatalogService(
        client: MockClient((request) {
          requests.add(request.url.toString());
          return handler(request);
        }),
      );
      addTearDown(catalog.dispose);
      return catalog;
    }

    test('an unusable chart answer shows the fallback catalog', () async {
      final requests = <String>[];
      final catalog = catalogWith(requests, (request) async {
        if (request.url.toString() == imdbUrl) {
          return http.Response(
            jsonEncode({
              'data': {
                'chartTitles': {'edges': []},
              },
            }),
            200,
          );
        }
        return cinemetaCatalog();
      });

      final results = await catalog.popularMovies(limit: 10);
      expect(results.map((item) => item.title), ['Fallback Test']);
      expect(requests, [imdbUrl, cinemetaPopularMovies]);
    });

    test('a failing fallback after an unusable chart answer reaches the caller',
        () async {
      final requests = <String>[];
      final catalog = catalogWith(requests, (request) async {
        if (request.url.toString() == imdbUrl) {
          return http.Response('unavailable', 503);
        }
        return http.Response('down', 500);
      });

      await expectLater(
        catalog.popularMovies(limit: 10),
        throwsA(isA<CatalogException>()),
      );
      expect(requests, [imdbUrl, cinemetaPopularMovies]);
    });

    test('a failed chart request falls back once and swallows its failure',
        () async {
      final requests = <String>[];
      final catalog = catalogWith(requests, (request) async {
        if (request.url.toString() == imdbUrl) {
          throw http.ClientException('offline', request.url);
        }
        return http.Response('down', 500);
      });

      expect(await catalog.popularMovies(limit: 10), isEmpty);
      expect(requests, [imdbUrl, cinemetaPopularMovies]);
    });

    test('a malformed chart body takes the guarded fallback', () async {
      final requests = <String>[];
      final catalog = catalogWith(requests, (request) async {
        if (request.url.toString() == imdbUrl) {
          return http.Response('{not json', 200);
        }
        return cinemetaCatalog();
      });

      final results = await catalog.popularMovies(limit: 10);
      expect(results.map((item) => item.title), ['Fallback Test']);
      expect(requests, [imdbUrl, cinemetaPopularMovies]);
    });
  });
}
