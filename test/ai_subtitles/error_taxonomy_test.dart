import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:orvix/ai_subtitles/core/cancel_token.dart';
import 'package:orvix/ai_subtitles/translate/validation/error_taxonomy.dart';

void main() {
  group('ErrorClassifier.fromHttp', () {
    ErrorClass classify(int status,
            {String body = '', Map<String, String> headers = const {}}) =>
        ErrorClassifier.fromHttp(status: status, body: body, headers: headers)
            .errorClass;

    test('maps auth, quota and config statuses', () {
      expect(classify(401), ErrorClass.auth);
      expect(classify(403, body: '{"error":{"status":"PERMISSION_DENIED"}}'),
          ErrorClass.auth);
      expect(
          classify(403,
              body: '{"error":{"message":"Generative Language API has not '
                  'been used in project 1 before","status":"PERMISSION_DENIED"}}'),
          ErrorClass.config);
      expect(
          classify(402, body: '{"error":{"message":"Insufficient credits"}}'),
          ErrorClass.dailyQuota);
      expect(
          classify(400,
              body: '{"error":{"code":400,"message":"API key not valid. '
                  'Please pass a valid API key.","status":"INVALID_ARGUMENT"}}'),
          ErrorClass.auth);
      expect(classify(400, body: '{"error":{"status":"INVALID_ARGUMENT"}}'),
          ErrorClass.config);
      expect(classify(404), ErrorClass.config);
    });

    test('maps server errors to transient', () {
      for (final status in <int>[408, 500, 502, 503, 504]) {
        expect(classify(status), ErrorClass.transient, reason: '$status');
      }
    });

    test('tells per-minute rate limits from daily quota', () {
      const perMinute = '{"error":{"code":429,"message":"You exceeded your '
          'current quota, please check your plan and billing details.",'
          '"status":"RESOURCE_EXHAUSTED","details":[{"@type":'
          '"type.googleapis.com/google.rpc.QuotaFailure","violations":[{'
          '"quotaId":"GenerateRequestsPerMinutePerProjectPerModel-FreeTier"}]},'
          '{"@type":"type.googleapis.com/google.rpc.RetryInfo",'
          '"retryDelay":"37s"}]}}';
      const perDay = '{"error":{"code":429,"status":"RESOURCE_EXHAUSTED",'
          '"details":[{"violations":[{"quotaId":'
          '"GenerateRequestsPerDayPerProjectPerModel-FreeTier"}]}]}}';
      final minute = ErrorClassifier.fromHttp(status: 429, body: perMinute);
      expect(minute.errorClass, ErrorClass.rateLimited);
      expect(minute.retryAfter, const Duration(seconds: 37));
      expect(minute.message, 'RESOURCE_EXHAUSTED');

      expect(classify(429, body: perDay), ErrorClass.dailyQuota);
      expect(
          classify(429,
              body: '{"error":{"code":"insufficient_quota","type":'
                  '"insufficient_quota"}}'),
          ErrorClass.dailyQuota);
      expect(classify(429, body: '{"error":"daily_quota_exceeded"}'),
          ErrorClass.dailyQuota);
      expect(classify(429), ErrorClass.rateLimited);
    });

    test('reads Retry-After as seconds or HTTP-date', () {
      expect(
          ErrorClassifier.fromHttp(
              status: 429,
              headers: <String, String>{'Retry-After': '12'}).retryAfter,
          const Duration(seconds: 12));
      final now = DateTime.utc(2026, 12, 11, 10, 0, 0);
      expect(
          ErrorClassifier.fromHttp(
            status: 503,
            headers: <String, String>{
              'retry-after': 'Fri, 11 Dec 2026 10:00:30 GMT',
            },
            now: now,
          ).retryAfter,
          const Duration(seconds: 30));
      expect(
          ErrorClassifier.parseRetryAfter('Fri, 11 Dec 2026 09:00:00 GMT',
              now: now),
          Duration.zero);
      expect(ErrorClassifier.parseRetryAfter('soon'), isNull);
      expect(ErrorClassifier.parseRetryAfter('1.5'),
          const Duration(milliseconds: 1500));
      expect(ErrorClassifier.parseGeminiRetryDelay('"retryDelay": "2.25s"'),
          const Duration(milliseconds: 2250));
    });

    test('never copies the body into the message', () {
      final error = ErrorClassifier.fromHttp(
          status: 400, body: '{"error":{"message":"secret-ish detail"}}');
      expect(error.toString(), isNot(contains('secret-ish')));
      final freeText = ErrorClassifier.fromHttp(
          status: 500, body: '{"error":"has spaces so not a code"}');
      expect(freeText.message, isEmpty);
    });
  });

  group('ErrorClassifier.fromException', () {
    test('classifies network, timeout, format and cancellation', () {
      expect(
          ErrorClassifier.fromException(
                  const SocketException('Failed host lookup: x'))
              .errorClass,
          ErrorClass.offline);
      expect(
          ErrorClassifier.fromException(http.ClientException(
                  'Failed host lookup: \'generativelanguage.googleapis.com\''))
              .errorClass,
          ErrorClass.offline);
      expect(
          ErrorClassifier.fromException(
                  http.ClientException('Connection refused'))
              .errorClass,
          ErrorClass.offline);
      expect(
          ErrorClassifier.fromException(http.ClientException(
                  'Connection closed while receiving data'))
              .errorClass,
          ErrorClass.transient);
      expect(ErrorClassifier.fromException(TimeoutException('t')).errorClass,
          ErrorClass.transient);
      expect(
          ErrorClassifier.fromException(const FormatException('x')).errorClass,
          ErrorClass.malformed);
      expect(
          ErrorClassifier.fromException(const CancelledException('seek'))
              .errorClass,
          ErrorClass.cancelled);
      expect(
          ErrorClassifier.fromException(
                  const TranslationFailure(ClassifiedError(ErrorClass.refusal)))
              .errorClass,
          ErrorClass.refusal);
    });

    test('recognises refusal reasons', () {
      for (final reason in <String>[
        'SAFETY',
        'PROHIBITED_CONTENT',
        'BLOCKLIST',
        'content_filter',
      ]) {
        expect(ErrorClassifier.isRefusalReason(reason), isTrue, reason: reason);
      }
      expect(ErrorClassifier.isRefusalReason('STOP'), isFalse);
      expect(ErrorClassifier.isRefusalReason('MAX_TOKENS'), isFalse);
      expect(ErrorClassifier.isRefusalReason(null), isFalse);
    });

    test('knows which classes are retryable', () {
      expect(const ClassifiedError(ErrorClass.rateLimited).retryable, isTrue);
      expect(const ClassifiedError(ErrorClass.transient).retryable, isTrue);
      expect(const ClassifiedError(ErrorClass.auth).retryable, isFalse);
      expect(const ClassifiedError(ErrorClass.dailyQuota).retryable, isFalse);
      expect(const ClassifiedError(ErrorClass.cancelled).retryable, isFalse);
    });
  });
}
