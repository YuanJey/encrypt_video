import 'package:flutter/foundation.dart';
import '../models/download_task.dart';

class TaskManager {
  static final TaskManager _instance = TaskManager._internal();

  factory TaskManager() {
    return _instance;
  }

  TaskManager._internal();

  final ValueNotifier<List<DownloadTask>> tasksNotifier = ValueNotifier([]);

  void addTask(DownloadTask task) {
    final updatedList = List<DownloadTask>.from(tasksNotifier.value)..insert(0, task);
    tasksNotifier.value = updatedList;
  }

  void removeTask(String id) {
    final updatedList = List<DownloadTask>.from(tasksNotifier.value)..removeWhere((t) => t.id == id);
    tasksNotifier.value = updatedList;
  }
}
