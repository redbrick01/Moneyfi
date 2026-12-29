import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'package:moneyfy/db/app_database.dart';
import 'package:moneyfy/features/auth/services/auth_service.dart';

enum DiagnosisSource { generated, localCache, serverCache, failed }

typedef DiagnosisOutcome = ({
  DiagnosisSource source,
  PortfolioDiagnosisCacheEntry? entry,
});

typedef DiagnosisRequest =
    Future<Map<String, dynamic>?> Function(Map<String, dynamic> input);

class PortfolioDiagnosisService {
  PortfolioDiagnosisService._(this._db, this._request);

  @visibleForTesting
  PortfolioDiagnosisService.forTesting(AppDatabase db, DiagnosisRequest request)
    : this._(db, request);

  static final instance = PortfolioDiagnosisService._(
    AppDatabase.instance,
    _invoke,
  );
  final AppDatabase _db;
  final DiagnosisRequest _request;
  final _requests = <String, Future<DiagnosisOutcome>>{};

  static Future<Map<String, dynamic>?> _invoke(
    Map<String, dynamic> input,
  ) async {
    final owner = AuthService.currentUser?.id;
    if (owner == null ||
        !await AuthService.ensureInitialized() ||
        AuthService.currentUser?.id != owner) {
      return null;
    }
    final response = await AuthService.client.functions.invoke(
      'get-portfolio-diagnosis',
      body: <String, Object?>{'portfolio': input},
    );
    if (response.status != 200 || response.data is! Map) return null;
    return Map<String, dynamic>.from(response.data as Map);
  }

  Future<DiagnosisOutcome> fetchDiagnosis({
    required Map<String, dynamic> portfolioInput,
    bool forceRefresh = false,
  }) async {
    final key = _buildPayloadKey();
    final digest = _inputDigest(portfolioInput);
    final saved = await fetchCachedDiagnosis(portfolioInput: portfolioInput);
    if (key != _buildPayloadKey()) {
      return (source: DiagnosisSource.failed, entry: null);
    }
    if (!forceRefresh && saved != null) {
      return (source: DiagnosisSource.localCache, entry: saved);
    }
    final requestKey = '$key:$digest';
    return _requests.putIfAbsent(
      requestKey,
      () => _fetch(key, portfolioInput, saved).whenComplete(() {
        _requests.remove(requestKey);
      }),
    );
  }

  Future<PortfolioDiagnosisCacheEntry?> fetchCachedDiagnosis({
    required Map<String, dynamic> portfolioInput,
  }) async {
    final key = _buildPayloadKey();
    Map<String, dynamic>? row;
    try {
      row = await _db.fetchPortfolioDiagnosisCache(payloadKey: key);
    } catch (error) {
      debugPrint(
        '[portfolio-diagnosis] cache unavailable: ${error.runtimeType}',
      );
      return null;
    }
    if (key != _buildPayloadKey() || row == null || !_valid(row['diagnosis'])) {
      return null;
    }
    final at = DateTime.tryParse(row['cached_at']?.toString() ?? '');
    if (at == null ||
        DateTime.now().difference(at) >= _cacheTtl ||
        row['diagnosis']['input_digest'] != _inputDigest(portfolioInput)) {
      return null;
    }
    return PortfolioDiagnosisCacheEntry(
      diagnosis: PortfolioDiagnosisResult.fromJson(
        Map<String, dynamic>.from(row['diagnosis'] as Map),
        model: row['model']?.toString(),
      ),
      cachedAt: at,
    );
  }

  static bool _valid(dynamic data) =>
      data is Map &&
      data['analysis_source'] == 'openai_model' &&
      data['summary'] is String &&
      (data['summary'] as String).trim().isNotEmpty;

  Future<DiagnosisOutcome> _fetch(
    String key,
    Map<String, dynamic> input,
    PortfolioDiagnosisCacheEntry? saved,
  ) async {
    DiagnosisOutcome failure() => (
      source: DiagnosisSource.failed,
      entry: key == _buildPayloadKey() ? saved : null,
    );
    try {
      final payload = await _request(input);
      final meta = payload?['meta'];
      final at = DateTime.tryParse(payload?['generated_at']?.toString() ?? '');
      if (key != _buildPayloadKey() ||
          payload == null ||
          payload['ok'] != true ||
          meta is! Map ||
          meta['used_fallback'] != false ||
          meta['cache_hit'] is! bool ||
          (meta['cache_hit'] == true && meta['portfolio_matched'] != true) ||
          meta['user_id'] != AuthService.currentUser?.id ||
          !_valid(payload['diagnosis']) ||
          at == null ||
          DateTime.now().difference(at) >= _cacheTtl) {
        return failure();
      }
      if (saved != null && !at.isAfter(saved.cachedAt)) {
        return (source: DiagnosisSource.localCache, entry: saved);
      }
      final json = Map<String, dynamic>.from(payload['diagnosis'] as Map);
      final model = payload['model']?.toString();
      final result = PortfolioDiagnosisResult.fromJson(json, model: model);
      await _db.savePortfolioDiagnosisCache(
        payloadKey: key,
        diagnosis: {...json, 'input_digest': _inputDigest(input)},
        model: model,
        generatedAt: at,
      );
      if (key != _buildPayloadKey()) return failure();
      return (
        source: meta['cache_hit'] == true
            ? DiagnosisSource.serverCache
            : DiagnosisSource.generated,
        entry: PortfolioDiagnosisCacheEntry(diagnosis: result, cachedAt: at),
      );
    } catch (error) {
      debugPrint('[portfolio-diagnosis] request failed: ${error.runtimeType}');
      return failure();
    }
  }
}

String _inputDigest(Map<String, dynamic> input) =>
    sha256.convert(utf8.encode(jsonEncode(input))).toString();

const Duration _cacheTtl = Duration(hours: 48);

String _buildPayloadKey() {
  final userId = AuthService.currentUser?.id.trim();
  if (userId != null && userId.isNotEmpty) {
    return 'portfolio_diagnosis:$userId';
  }
  return 'portfolio_diagnosis:local';
}

class PortfolioDiagnosisResult {
  const PortfolioDiagnosisResult({
    required this.summary,
    required this.strengths,
    required this.weaknesses,
    required this.suggestions,
    required this.uncertainty,
    this.model,
  });

  factory PortfolioDiagnosisResult.fromJson(
    Map<String, dynamic> json, {
    String? model,
  }) {
    final strengths = _asStringList(json['strengths']);
    final weaknesses = _asStringList(json['weaknesses']);
    final suggestions = _asStringList(json['suggestions']);
    final summary = _asString(json['summary'], fallback: '진단 요약이 없습니다.');
    final uncertainty = json['uncertainty'] is bool
        ? json['uncertainty'] as bool
        : true;

    return PortfolioDiagnosisResult(
      summary: summary,
      strengths: strengths,
      weaknesses: weaknesses,
      suggestions: suggestions,
      uncertainty: uncertainty,
      model: model,
    );
  }

  final String summary;
  final List<String> strengths;
  final List<String> weaknesses;
  final List<String> suggestions;
  final bool uncertainty;
  final String? model;
}

class PortfolioDiagnosisCacheEntry {
  const PortfolioDiagnosisCacheEntry({
    required this.diagnosis,
    required this.cachedAt,
  });

  final PortfolioDiagnosisResult diagnosis;
  final DateTime cachedAt;
}

String _asString(dynamic value, {required String fallback}) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? fallback : text;
}

List<String> _asStringList(dynamic value) {
  if (value is! List) return const [];
  return value
      .map((item) => '$item'.trim())
      .where((item) => item.isNotEmpty)
      .toList(growable: false);
}
