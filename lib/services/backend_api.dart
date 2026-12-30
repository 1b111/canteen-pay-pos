import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/models.dart';
import 'services.dart';
import 'till_auth.dart';

/// Talks to the School Vault backend.
///
/// One open connection is kept and reused, so a sale does not pay for a fresh
/// secure handshake each time.
class HttpBackendApi implements BackendApi {
  HttpBackendApi(this._baseUrl);

  /// Resolves to the backend address ("https://…", no trailing slash).
  final Future<String> Function() _baseUrl;
  final http.Client _client = http.Client();

  static const _headers = {'Content-Type': 'application/json'};

  Future<Uri> _uri(String path) async {
    final base = await _baseUrl();
    if (base.isEmpty) {
      throw const AppError(
        'The server address is not set. Ask the office to check Settings.',
      );
    }
    return Uri.parse('$base$path');
  }

  /// Opens the connection ahead of the first sale.
  Future<void> warmUp() async {
    try {
      await _client
          .get(await _uri('/api/health'))
          .timeout(const Duration(seconds: 8));
    } catch (_) {}
  }

  /// Asks the server to sign this till in to the database (see TillAuth).
  /// Gives back whatever came, or [TillAnswer.nothing]; it is for the caller
  /// to decide what that means and how long to wait. Uses the connection
  /// that is already open, so it costs one short exchange.
  Future<TillAnswer> tillSignIn(String tab, String phone) async {
    try {
      final base = await _baseUrl();
      if (base.isEmpty) return TillAnswer.nothing;
      final resp = await _client.post(
        Uri.parse('$base/api/till/sign-in'),
        headers: _headers,
        body: jsonEncode({'tab': tab, 'phone': phone}),
      );
      Map<String, dynamic>? json;
      try {
        final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
        if (decoded is Map<String, dynamic>) json = decoded;
      } catch (_) {
        // Not our server's answer (an error page, for instance).
      }
      return TillAnswer(resp.statusCode, json);
    } catch (_) {
      return TillAnswer.nothing;
    }
  }

  Future<Map<String, dynamic>> _send(
    String method,
    String path, {
    Map<String, Object?>? body,
    Duration timeout = const Duration(seconds: 20),
    bool moneyMoves = false,
  }) async {
    final uri = await _uri(path);
    http.Response resp;
    try {
      final call = method == 'GET'
          ? _client.get(uri)
          : _client.post(uri, headers: _headers, body: jsonEncode(body ?? {}));
      resp = await call.timeout(timeout);
    } on TimeoutException {
      throw AppError(
        'The server took too long to answer.',
        uncertain: moneyMoves,
      );
    } catch (_) {
      throw AppError(
        'No connection to the server. Check the internet.',
        uncertain: moneyMoves,
      );
    }

    Map<String, dynamic> json;
    try {
      final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
      json = decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};
    } catch (_) {
      // Not our backend's answer (a gateway page, for instance). For a sale
      // that means we cannot tell whether it went through.
      throw AppError(
        'The server gave an unexpected answer (${resp.statusCode}).',
        uncertain: moneyMoves && resp.statusCode >= 500,
      );
    }

    if (json['success'] == true) return json;
    // "Still running" and "stopped half-way" are not refusals: the money may
    // have moved. Both are settled by asking for the request's status.
    if (json['inProgress'] == true || json['unknownOutcome'] == true) {
      throw AppError(
        '${json['message'] ?? 'Already being processed'}',
        uncertain: true,
        details: json,
      );
    }
    throw AppError('${json['message'] ?? 'Request failed'}', details: json);
  }

  @override
  Future<ChargePreview> charge(String txnType, double amount) async {
    final j = await _send(
      'POST',
      '/api/charge',
      body: {'txnType': txnType, 'amount': amount},
      timeout: const Duration(seconds: 10),
    );
    final charge = (j['totalCharge'] as num?)?.toDouble() ?? 0;
    return ChargePreview(
      totalCharge: charge,
      totalPayable: (j['totalPayable'] as num?)?.toDouble() ?? amount + charge,
    );
  }

  @override
  Future<PurchaseResult> purchase({
    required String studentID,
    required String vendorID,
    required double amount,
    required String ref,
    required String requestId,
    String attendantID = '',
  }) async {
    final j = await _send(
      'POST',
      '/api/purchase',
      body: {
        'studentID': studentID,
        'vendorID': vendorID,
        'amount': amount,
        'ref': ref,
        'requestId': requestId,
        if (attendantID.isNotEmpty) 'attendantID': attendantID,
      },
      moneyMoves: true,
    );
    return PurchaseResult.fromJson(j, amount);
  }

  @override
  Future<WithdrawResult> withdraw({
    required String vendorID,
    required double amount,
    required String note,
    required String requestId,
    String attendantID = '',
  }) async {
    // Only the vendor's id goes up. The server pays the number saved against
    // that vendor; there is deliberately no phone number in this request,
    // even when an attendant asks for the withdrawal.
    final j = await _send(
      'POST',
      '/api/withdraw',
      body: {
        'vendorID': vendorID,
        'amount': amount,
        'note': note.isEmpty ? 'Cash withdrawal' : note,
        'requestId': requestId,
        if (attendantID.isNotEmpty) 'attendantID': attendantID,
      },
      timeout: const Duration(seconds: 45),
      moneyMoves: true,
    );
    return WithdrawResult.fromJson(j);
  }

  @override
  Future<PurchaseResult> cashDeposit({
    required String studentID,
    required String vendorID,
    required double amount,
    required String ref,
    required String requestId,
    String attendantID = '',
  }) async {
    final j = await _send(
      'POST',
      '/api/cash-deposit',
      body: {
        'studentID': studentID,
        'vendorID': vendorID,
        'amount': amount,
        'ref': ref,
        'requestId': requestId,
        if (attendantID.isNotEmpty) 'attendantID': attendantID,
      },
      moneyMoves: true,
    );
    return PurchaseResult.fromJson(j, amount);
  }

  @override
  Future<PurchaseResult> cashWithdraw({
    required String studentID,
    required String vendorID,
    required double amount,
    required String requestId,
    String attendantID = '',
  }) async {
    final j = await _send(
      'POST',
      '/api/cash-withdraw',
      body: {
        'studentID': studentID,
        'vendorID': vendorID,
        'amount': amount,
        'ref': Txn.refFingerprint,
        'requestId': requestId,
        if (attendantID.isNotEmpty) 'attendantID': attendantID,
      },
      moneyMoves: true,
    );
    return PurchaseResult.fromJson(j, amount);
  }

  @override
  Future<Student?> cardLookup(String cardKey) async {
    try {
      final j = await _send(
        'GET',
        '/api/card/${Uri.encodeComponent(cardKey)}',
        timeout: const Duration(seconds: 10),
      );
      final s = j['student'];
      if (s is! Map) return null;
      final id = '${j['studentID'] ?? s['id'] ?? ''}';
      if (id.isEmpty) return null;
      return Student.fromMap(id, s.cast<Object?, Object?>());
    } on AppError {
      return null;
    }
  }

  @override
  Future<RequestStatus> requestStatus(String scope, String requestId) async {
    final uri = await _uri('/api/request-status/$scope/$requestId');
    final resp = await _client.get(uri).timeout(const Duration(seconds: 10));
    // A server that has not been updated yet does not know this address.
    if (resp.statusCode == 404) {
      return const RequestStatus(RequestState.cannotTell);
    }
    final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
    if (decoded is! Map<String, dynamic> || decoded['success'] != true) {
      return const RequestStatus(RequestState.cannotTell);
    }
    switch (decoded['state']) {
      case 'done':
        final result = decoded['result'];
        return RequestStatus(
          RequestState.done,
          code: (decoded['code'] as num?)?.toInt() ?? 200,
          result: result is Map<String, dynamic> ? result : const {},
        );
      case 'processing':
        return const RequestStatus(RequestState.processing);
      case 'error':
        return const RequestStatus(RequestState.cannotTell);
      default:
        return const RequestStatus(RequestState.unknown);
    }
  }
}
