import 'package:flutter/material.dart';
import 'home_screen.dart';
import 'browser_screen.dart';
import 'task_list_screen.dart';
import '../services/task_manager.dart';
import '../models/download_task.dart';
class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  int _currentIndex = 0;

  final List<Widget> _pages = [
    const HomeScreen(),
    const BrowserScreen(),
    const TaskListScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _currentIndex,
        children: _pages,
      ),
      bottomNavigationBar: ValueListenableBuilder(
        valueListenable: TaskManager().tasksNotifier,
        builder: (context, tasks, child) {
          final activeTasks = tasks.where((t) => t.state != TaskState.completed && t.state != TaskState.error).length;
          return BottomNavigationBar(
            currentIndex: _currentIndex,
            onTap: (index) {
              setState(() {
                _currentIndex = index;
              });
            },
            items: [
              const BottomNavigationBarItem(
                icon: Icon(Icons.home),
                label: 'Home',
              ),
              const BottomNavigationBarItem(
                icon: Icon(Icons.travel_explore),
                label: 'Browser',
              ),
              BottomNavigationBarItem(
                icon: activeTasks > 0 
                  ? Badge(label: Text('$activeTasks'), child: const Icon(Icons.download))
                  : const Icon(Icons.download),
                label: 'Tasks',
              ),
            ],
          );
        }
      ),
    );
  }
}
