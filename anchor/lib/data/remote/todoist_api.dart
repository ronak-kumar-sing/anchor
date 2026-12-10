import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../../models/task_model.dart';

/// Todoist REST API v1 client.
class TodoistApi {
  final Dio _dio;
  String? _apiToken;

  TodoistApi({Dio? dio}) : _dio = dio ?? Dio(BaseOptions(
    baseUrl: 'https://api.todoist.com/api/v1',
    connectTimeout: const Duration(seconds: 10),
    receiveTimeout: const Duration(seconds: 10),
  ));

  /// Set the API token for authentication.
  void setToken(String token) {
    _apiToken = token;
    _dio.options.headers['Authorization'] = 'Bearer $token';
  }

  /// Check if authenticated.
  bool get isAuthenticated => _apiToken != null && _apiToken!.isNotEmpty;

  /// Test connectivity — fetches 1 task, returns true on success.
  Future<bool> testConnection() async {
    final result = await testConnectionWithDetails();
    return result.$1;
  }

  /// Test connectivity with details — fetches 1 task, returns (success, errorMsg)
  Future<(bool, String?)> testConnectionWithDetails() async {
    if (!isAuthenticated) return (false, 'API token is not set');
    try {
      final response = await _dio.get(
        '/tasks',
        queryParameters: {'limit': 1},
      );
      if (response.statusCode == 200) {
        return (true, null);
      }
      return (false, 'HTTP ${response.statusCode}: ${response.statusMessage}');
    } on DioException catch (e) {
      final statusCode = e.response?.statusCode;
      final body = e.response?.data;
      String errorDetail;
      switch (statusCode) {
        case 401:
          errorDetail = 'Unauthorized: Invalid API token. Please check your token.';
          break;
        case 403:
          errorDetail = 'Forbidden: Access denied. Check your token permissions.';
          break;
        case 404:
          errorDetail = 'Not Found: Endpoint not found.';
          break;
        case 429:
          errorDetail = 'Rate limited: Too many requests — try again later.';
          break;
        default:
          errorDetail = 'HTTP $statusCode: ${body ?? e.message}';
      }
      debugPrint('Todoist testConnection error ($statusCode): $body');
      return (false, errorDetail);
    } catch (e) {
      debugPrint('Todoist testConnection error: $e');
      return (false, 'Connection error: $e');
    }
  }

  /// Convert Todoist API priority (`4=P1 urgent .. 1=P4 normal`) to Anchor (`1=High .. 4=Normal`).
  static int fromTodoistPriority(int raw) => (5 - raw).clamp(1, 4);

  /// Convert Anchor priority (`1=High .. 4=Normal`) to Todoist API priority (`4=P1 .. 1=P4`).
  static int toTodoistPriority(int anchorPriority) =>
      (5 - anchorPriority).clamp(1, 4);

  /// Extract results array from paginated v1 response.
  List<dynamic> _extractResults(Response response) {
    final data = response.data;
    if (data is Map<String, dynamic> && data.containsKey('results')) {
      return data['results'] as List<dynamic>;
    }
    if (data is List) return data;
    return [];
  }

  /// Fetch all pages from a cursor-paginated Todoist v1 endpoint.
  Future<List<Map<String, dynamic>>> _getPaginated(
    String path, {
    Map<String, dynamic>? queryParameters,
  }) async {
    final all = <Map<String, dynamic>>[];
    String? cursor;
    do {
      final params = <String, dynamic>{
        ...?queryParameters,
        if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
      };
      final response = await _dio.get(
        path,
        queryParameters: params.isEmpty ? null : params,
      );
      all.addAll(_extractResults(response).cast<Map<String, dynamic>>());
      final data = response.data;
      cursor = data is Map<String, dynamic>
          ? data['next_cursor']?.toString()
          : null;
    } while (cursor != null && cursor.isNotEmpty);
    return all;
  }

  /// Get all active tasks (all cursor pages), plus whether the fetch succeeded.
  Future<(bool, List<TaskModel>)> getTasksWithStatus({
    Map<String, String> projectNamesById = const {},
  }) async {
    if (!isAuthenticated) return (false, <TaskModel>[]);
    try {
      final results = await _getPaginated('/tasks');
      return (
        true,
        results
            .map((json) => _mapTodoistTask(json, projectNamesById: projectNamesById))
            .toList(),
      );
    } catch (e) {
      debugPrint('Todoist getTasks error: $e');
      return (false, <TaskModel>[]);
    }
  }

  /// Get all active tasks across all pages.
  Future<List<TaskModel>> getTasks({
    Map<String, String> projectNamesById = const {},
  }) async {
    final (_, tasks) = await getTasksWithStatus(projectNamesById: projectNamesById);
    return tasks;
  }

  /// Get tasks by project ID across all pages.
  Future<List<TaskModel>> getTasksByProject(
    String projectId, {
    Map<String, String> projectNamesById = const {},
  }) async {
    if (!isAuthenticated) return [];
    try {
      final results = await _getPaginated(
        '/tasks',
        queryParameters: {'project_id': projectId},
      );
      return results
          .map((json) => _mapTodoistTask(json, projectNamesById: projectNamesById))
          .toList();
    } catch (e) {
      debugPrint('Todoist getTasksByProject error: $e');
      return [];
    }
  }

  /// Create a new task (optionally as a subtask via [parentId]).
  Future<TaskModel?> createTask({
    required String title,
    String? description,
    DateTime? dueDate,
    int priority = 4,
    String? projectId,
    String? parentId,
    List<String> labels = const [],
  }) async {
    if (!isAuthenticated) return null;
    try {
      final body = <String, dynamic>{
        'content': title,
        'priority': toTodoistPriority(priority),
        if (description != null && description.isNotEmpty)
          'description': description,
        if (dueDate != null) 'due_date': _formatDate(dueDate),
        if (projectId != null && projectId.isNotEmpty) 'project_id': projectId,
        if (parentId != null && parentId.isNotEmpty) 'parent_id': parentId,
        if (labels.isNotEmpty) 'labels': labels,
      };
      final response = await _dio.post('/tasks', data: body);
      return _mapTodoistTask(response.data as Map<String, dynamic>);
    } catch (e) {
      debugPrint('Todoist createTask error: $e');
      return null;
    }
  }

  /// Update an existing task.
  Future<bool> updateTask({
    required String todoistId,
    String? title,
    String? description,
    DateTime? dueDate,
    int? priority,
    List<String>? labels,
  }) async {
    if (!isAuthenticated) return false;
    try {
      final body = <String, dynamic>{
        'content': ?title,
        'description': ?description,
        if (dueDate != null) 'due_date': _formatDate(dueDate),
        if (priority != null) 'priority': toTodoistPriority(priority),
        'labels': ?labels,
      };
      await _dio.post('/tasks/$todoistId', data: body);
      return true;
    } catch (e) {
      debugPrint('Todoist updateTask error: $e');
      return false;
    }
  }

  /// Close (complete) a task.
  Future<bool> closeTask(String todoistId) async {
    if (!isAuthenticated) return false;
    try {
      await _dio.post('/tasks/$todoistId/close');
      return true;
    } catch (e) {
      debugPrint('Todoist closeTask error: $e');
      return false;
    }
  }

  /// Reopen a completed task.
  Future<bool> reopenTask(String todoistId) async {
    if (!isAuthenticated) return false;
    try {
      await _dio.post('/tasks/$todoistId/reopen');
      return true;
    } catch (e) {
      debugPrint('Todoist reopenTask error: $e');
      return false;
    }
  }

  /// Delete a task.
  Future<bool> deleteTask(String todoistId) async {
    if (!isAuthenticated) return false;
    try {
      await _dio.delete('/tasks/$todoistId');
      return true;
    } catch (e) {
      debugPrint('Todoist deleteTask error: $e');
      return false;
    }
  }

  /// Get all projects across all pages.
  Future<List<Map<String, dynamic>>> getProjects() async {
    if (!isAuthenticated) return [];
    try {
      return await _getPaginated('/projects');
    } catch (e) {
      debugPrint('Todoist getProjects error: $e');
      return [];
    }
  }

  /// Create a new project, returns its ID.
  Future<Map<String, dynamic>?> createProject({
    required String name,
    String color = 'grape',
  }) async {
    if (!isAuthenticated) return null;
    try {
      final response = await _dio.post('/projects', data: {
        'name': name,
        'color': color,
      });
      return response.data as Map<String, dynamic>?;
    } catch (e) {
      debugPrint('Todoist createProject error: $e');
      return null;
    }
  }

  /// Find a project by name, returns its ID or null.
  Future<String?> findProjectByName(String name) async {
    final projects = await getProjects();
    for (final project in projects) {
      if (project['name'] == name) return project['id']?.toString();
    }
    return null;
  }

  /// Ensure a project exists, creating it if needed. Returns project ID.
  Future<String?> getOrCreateProject(String name) async {
    final existing = await findProjectByName(name);
    if (existing != null) return existing;
    final created = await createProject(name: name);
    return created?['id']?.toString();
  }

  /// Add a comment to a task.
  Future<bool> addComment({
    required String taskId,
    required String content,
  }) async {
    if (!isAuthenticated) return false;
    try {
      await _dio.post('/comments', data: {
        'task_id': taskId,
        'content': content,
      });
      return true;
    } catch (e) {
      debugPrint('Todoist addComment error: $e');
      return false;
    }
  }

  /// Get all labels.
  Future<List<Map<String, dynamic>>> getLabels() async {
    if (!isAuthenticated) return [];
    try {
      final response = await _dio.get('/labels');
      final results = _extractResults(response);
      return results.cast<Map<String, dynamic>>();
    } catch (e) {
      debugPrint('Todoist getLabels error: $e');
      return [];
    }
  }

  /// Map Todoist API response to TaskModel (including subtask hierarchy & order).
  TaskModel _mapTodoistTask(
    Map<String, dynamic> json, {
    Map<String, String> projectNamesById = const {},
  }) {
    final due = json['due'] as Map<String, dynamic>?;
    DateTime? dueDate;
    if (due != null) {
      final dateStr = (due['datetime'] as String?) ?? (due['date'] as String?);
      if (dateStr != null) {
        dueDate = DateTime.tryParse(dateStr);
      }
    }

    final labels = (json['labels'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList() ??
        [];
    String? label;
    if (labels.isNotEmpty) label = labels.first;

    final rawPriority = (json['priority'] as num?)?.toInt() ?? 1;
    final projectId = json['project_id']?.toString();
    final rawParentId = json['parent_id']?.toString();
    final cleanParentId =
        (rawParentId != null && rawParentId.isNotEmpty) ? rawParentId : null;
    final childOrder =
        ((json['child_order'] ?? json['order']) as num?)?.toInt() ?? 0;

    return TaskModel(
      id: 'todoist_${json['id']}',
      title: (json['content'] as String? ?? '').trim(),
      description: json['description'] as String?,
      dueDate: dueDate,
      priority: fromTodoistPriority(rawPriority),
      label: label,
      projectName: projectId != null
          ? (projectNamesById[projectId] ?? projectId)
          : null,
      projectId: projectId,
      parentId: cleanParentId != null ? 'todoist_$cleanParentId' : null,
      todoistParentId: cleanParentId,
      sortOrder: childOrder,
      isCompleted: (json['is_completed'] as bool? ?? false) ||
          (json['checked'] as bool? ?? false),
      source: 'todoist',
      todoistId: json['id']?.toString(),
    );
  }

  String _formatDate(DateTime date) {
    return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  }
}
