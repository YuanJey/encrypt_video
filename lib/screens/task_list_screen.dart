import 'package:flutter/material.dart';
import '../services/task_manager.dart';
import '../models/download_task.dart';
import '../services/headless_extractor_service.dart';

class TaskListScreen extends StatelessWidget {
  const TaskListScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Download Tasks'),
      ),
      body: ValueListenableBuilder<List<DownloadTask>>(
        valueListenable: TaskManager().tasksNotifier,
        builder: (context, tasks, child) {
          if (tasks.isEmpty) {
            return const Center(
              child: Text("No active tasks"),
            );
          }

          return ListView.builder(
            itemCount: tasks.length,
            itemBuilder: (context, index) {
              final task = tasks[index];
              return ListenableBuilder(
                listenable: task,
                builder: (context, child) {
                  IconData stateIcon;
                  Color stateColor;
                  switch (task.state) {
                    case TaskState.completed:
                      stateIcon = Icons.check_circle;
                      stateColor = Colors.green;
                      break;
                    case TaskState.error:
                      stateIcon = Icons.error;
                      stateColor = Colors.red;
                      break;
                    default:
                      stateIcon = Icons.downloading;
                      stateColor = Colors.blue;
                      break;
                  }

                  return Card(
                    margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    child: ListTile(
                      leading: Icon(stateIcon, color: stateColor),
                      title: Text(
                        task.fileName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(task.statusMessage),
                          const SizedBox(height: 8),
                          if (task.isLive && task.state == TaskState.downloading) ...[
                            Row(
                              children: [
                                Expanded(
                                  child: LinearProgressIndicator(
                                    value: null,
                                    backgroundColor: Colors.grey[800],
                                    color: Colors.redAccent,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text('${(task.downloadedBytes / 1024 / 1024).toStringAsFixed(1)} MB'),
                              ],
                            ),
                          ] else ...[
                            LinearProgressIndicator(
                              value: task.state == TaskState.pending ? 0 : task.progress,
                              backgroundColor: Colors.grey[800],
                              color: Theme.of(context).primaryColor,
                            ),
                          ],
                          if (task.state == TaskState.error) ...[
                            const SizedBox(height: 4),
                            Text(task.errorMessage ?? "Unknown error", style: const TextStyle(color: Colors.red, fontSize: 12)),
                          ]
                        ],
                      ),
                      trailing: task.isLive && task.state == TaskState.downloading
                          ? IconButton(
                              icon: const Icon(Icons.stop_circle, color: Colors.redAccent, size: 32),
                              onPressed: () {
                                task.stopRecording();
                              },
                            )
                          : IconButton(
                              icon: const Icon(Icons.close),
                              onPressed: () {
                                TaskManager().removeTask(task.id);
                              },
                            ),
                    ),
                  );
                },
              );
            },
          );
        },
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () {
          final TextEditingController urlController = TextEditingController();
          showDialog(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('Auto-Record Live Stream'),
              content: TextField(
                controller: urlController,
                decoration: const InputDecoration(
                  hintText: 'https://stripchat.com/...',
                  labelText: 'Live Stream URL',
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                TextButton(
                  onPressed: () {
                    final url = urlController.text.trim();
                    if (url.isNotEmpty) {
                      HeadlessExtractorService().startExtraction(url);
                      Navigator.pop(context);
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Headless extractor started in background...')),
                      );
                    }
                  },
                  child: const Text('Start'),
                ),
              ],
            ),
          );
        },
        child: const Icon(Icons.add),
      ),
    );
  }
}
