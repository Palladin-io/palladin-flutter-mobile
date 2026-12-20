import 'package:dio/dio.dart';

import '../../domain/entities/submission_review.dart';

/// REST boundary of Agent submissions (`/api/submissions`, `/api/approver-keys`).
/// Responses are structural or ciphertext; plaintext never crosses it.
class SubmissionRemoteDatasource {
  SubmissionRemoteDatasource(this._dio);

  final Dio _dio;

  Future<List<Map<String, dynamic>>> list(SubmissionListState state) async {
    final response = await _dio.get<Map<String, dynamic>>(
      '/api/submissions',
      queryParameters: {'state': state.name},
    );
    final items = response.data?['items'];
    return items is List
        ? items.whereType<Map>().map(Map<String, dynamic>.from).toList()
        : const [];
  }

  /// `{ submission, agentSigningKey }`.
  Future<Map<String, dynamic>> detail(String submissionId) async {
    final response = await _dio.get<Map<String, dynamic>>(
      '/api/submissions/${Uri.encodeComponent(submissionId)}',
    );
    return response.data ?? const {};
  }

  /// `{ status, manifest, myWraps, ... }`.
  Future<Map<String, dynamic>> approverKeys() async {
    final response = await _dio.get<Map<String, dynamic>>('/api/approver-keys');
    return response.data ?? const {};
  }

  Future<Response<Map<String, dynamic>>> approveNew(
    String submissionId,
    Map<String, dynamic> body,
  ) => _decision(submissionId, 'approve-new', body);

  Future<Response<Map<String, dynamic>>> approveNewMcp(
    String submissionId,
    Map<String, dynamic> body,
  ) => _decision(submissionId, 'approve-new-mcp', body);

  Future<Response<Map<String, dynamic>>> approveUpdate(
    String submissionId,
    Map<String, dynamic> body,
  ) => _decision(submissionId, 'approve-update', body);

  // Route-only FastEndpoints mutations need a JSON body to avoid HTTP 415.
  Future<void> deny(String submissionId) async =>
      _dio.post<void>('${_path(submissionId)}/deny', data: const {});

  Future<void> restore(String submissionId) async =>
      _dio.post<void>('${_path(submissionId)}/restore', data: const {});

  Future<Response<Map<String, dynamic>>> _decision(
    String submissionId,
    String route,
    Map<String, dynamic> body,
  ) => _dio.post<Map<String, dynamic>>(
    '${_path(submissionId)}/$route',
    data: body,
    // A 409 carries the value-free `{ code }` the reviewer needs.
    options: Options(
      validateStatus: (status) => status == 200 || status == 409,
    ),
  );

  String _path(String submissionId) =>
      '/api/submissions/${Uri.encodeComponent(submissionId)}';
}
