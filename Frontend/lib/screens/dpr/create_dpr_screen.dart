import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:dio/dio.dart';
import 'package:image_picker/image_picker.dart';
import 'package:file_picker/file_picker.dart';

import 'package:construction_erp/core/services/app_colors.dart';
import 'package:construction_erp/controllers/dpr/dpr_controller.dart';
import 'package:construction_erp/controllers/core_providers.dart';
import 'package:construction_erp/controllers/worker/worker_controller.dart';
import 'package:construction_erp/models/task.dart';
import 'package:construction_erp/controllers/task/task_controller.dart';
import 'package:construction_erp/screens/attendance/mark_attendance_screen.dart';

// --- DATA PROVIDERS (STRICTLY PROJECT-SCOPED & AUTO-DISPOSING) ---

final projectsProvider = FutureProvider.autoDispose<List<dynamic>>((ref) async {
  try {
    final dioClient = ref.watch(dioClientProvider);
    final response = await dioClient.dio.get('/projects');
    return response.data['data'] as List<dynamic>;
  } catch (e) {
    return [{'id': 'p1', 'name': 'Fallback Project A'}];
  }
});

final tasksProvider = FutureProvider.autoDispose.family<List<Task>, String?>((ref, projectId) async {
  if (projectId == null || projectId.isEmpty) return [];
  final taskController = ref.read(taskControllerProvider.notifier);
  return await taskController.getAllTasksForProject(projectId);
});

final materialsProvider = FutureProvider.autoDispose.family<List<dynamic>, String?>((ref, projectId) async {
  if (projectId == null || projectId.isEmpty) return [];
  try {
    final dioClient = ref.watch(dioClientProvider);
    final response = await dioClient.dio.get(
      '/inventory/project/$projectId',
      queryParameters: {'limit': 200},
    );
    final List<dynamic> rawMaterials = response.data['data']?['materials'] ?? [];
    return rawMaterials.map((item) {
      final mat = item['material'] as Map<String, dynamic>?;
      return {
        'id': mat?['id'] ?? item['materialId'] ?? item['id'],
        'name': mat?['name'] ?? item['name'] ?? 'Unknown Material',
        'unit': mat?['unit'] ?? item['unit'] ?? 'Nos',
        'quantityAvailable': (item['quantityAvailable'] ?? item['quantity'] ?? 0).toDouble(),
      };
    }).toList();
  } catch (e) {
    return [];
  }
});

final equipmentProvider = FutureProvider.autoDispose.family<List<dynamic>, String?>((ref, projectId) async {
  if (projectId == null || projectId.isEmpty) return [];
  try {
    final dioClient = ref.watch(dioClientProvider);
    final response = await dioClient.dio.get(
      '/inventory/project/$projectId',
      queryParameters: {'limit': 200},
    );
    final List<dynamic> rawData = response.data['data']?['equipment'] ?? [];
    return rawData.map((item) {
      if (item['equipment'] != null) {
        return {'id': item['equipment']['id'], 'name': item['equipment']['name']};
      }
      return item;
    }).toList();
  } catch (e) {
    try {
      final dioClient = ref.watch(dioClientProvider);
      final fallbackResponse = await dioClient.dio.get(
        '/inventory/equipment',
        queryParameters: {'projectId': projectId},
      );
      final List<dynamic> rawData = fallbackResponse.data['data'] ?? [];
      return rawData.map((item) {
        if (item['equipment'] != null) {
          return {'id': item['equipment']['id'], 'name': item['equipment']['name']};
        }
        return item;
      }).toList();
    } catch (_) {
      return [];
    }
  }
});

final vendorsProvider = FutureProvider.autoDispose.family<List<dynamic>, String?>((ref, projectId) async {
  if (projectId == null || projectId.isEmpty) return [];
  try {
    final dioClient = ref.watch(dioClientProvider);
    final response = await dioClient.dio.get('/subcontractors', queryParameters: {'projectId': projectId});
    return response.data['data'] as List<dynamic>;
  } catch (e) { return []; }
});

final projectUsersProvider = FutureProvider.autoDispose.family<List<dynamic>, String?>((ref, projectId) async {
  if (projectId == null || projectId.isEmpty) return [];
  try {
    final dioClient = ref.watch(dioClientProvider);
    final response = await dioClient.dio.get('/users', queryParameters: {'projectId': projectId}); 
    return response.data['data'] as List<dynamic>;
  } catch (e) { return []; }
});

class CreateDPRScreen extends ConsumerStatefulWidget {
  final ScrollController scrollController;
  final String projectId; 

  const CreateDPRScreen({super.key, required this.scrollController, required this.projectId});

  @override
  ConsumerState<CreateDPRScreen> createState() => _CreateDPRScreenState();
}

class _CreateDPRScreenState extends ConsumerState<CreateDPRScreen> {
  final _formKey = GlobalKey<FormState>();
  bool _isSubmitting = false;

  final List<File> _selectedImages = [];
  final ImagePicker _picker = ImagePicker();
  final List<File> _selectedDocuments = [];

  final TextEditingController _dateController = TextEditingController();
  final TextEditingController _descriptionController = TextEditingController();
  final TextEditingController _challengesController = TextEditingController();
  final TextEditingController _safetyObservationsController = TextEditingController();
  final TextEditingController _qualityAndIssuesController = TextEditingController();
  
  final TextEditingController _completedTaskPercent = TextEditingController();
  final List<TextEditingController> _completedSubtasks = [TextEditingController()];
  final TextEditingController _nextDayPlanAndPendingController = TextEditingController();

  String? _selectedProjectId;
  String? _selectedManagerId;
  String? _selectedEngineerId;
  String? _selectedVisitor;
  String? _completedTask;
  String? _nextDayTask;
  String _selectedWeather = "Sunny";
  bool _noQualityIssues = false;

  int _workers = 0;
  int _staff = 0;
  bool _isLoadingAttendance = false;
  DateTime _selectedDate = DateTime.now();
  
  int get _total => _workers + _staff;

  final List<_MaterialRow> _materials = [_MaterialRow()];
  final List<_EquipmentRow> _equipments = [_EquipmentRow()];
  final List<_SubcontractorRow> _subcontractors = [_SubcontractorRow()];

  @override
  void initState() {
    super.initState();
    _selectedProjectId = widget.projectId;
    _dateController.text = DateFormat("dd/MM/yyyy").format(_selectedDate);
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadAttendanceSummary());
  }

  @override
  void dispose() {
    _dateController.dispose();
    _descriptionController.dispose();
    _challengesController.dispose();
    _safetyObservationsController.dispose();
    _qualityAndIssuesController.dispose();
    _completedTaskPercent.dispose();
    _nextDayPlanAndPendingController.dispose();
    for (var c in _completedSubtasks) { c.dispose(); }
    for (var m in _materials) { m.dispose(); }
    for (var e in _equipments) { e.dispose(); }
    for (var s in _subcontractors) { s.dispose(); }
    super.dispose();
  }

  Future<void> _loadAttendanceSummary() async {
    final projectId = _selectedProjectId;
    if (projectId == null || projectId.isEmpty) return;

    if (mounted) setState(() => _isLoadingAttendance = true);

    try {
      final formattedDate = DateFormat('yyyy-MM-dd').format(_selectedDate);
      final dioClient = ref.read(dioClientProvider);

      int workersPresent = 0;
      int staffPresent = 0;

      // 1. Fetch Worker attendance from DB
      try {
        final savedWorkerRecords = await ref
            .read(workerControllerProvider.notifier)
            .getSavedAttendance(projectId: projectId, date: _selectedDate);

        for (final record in savedWorkerRecords) {
          final status = record['status']?.toString().toUpperCase() ?? 'PRESENT';
          if (status != 'ABSENT') {
            workersPresent++;
          }
        }
      } catch (_) {}

      // 2. Fetch Staff attendance from DB
      try {
        final staffRes = await dioClient.dio.get(
          '/attendance/team',
          queryParameters: {'startDate': formattedDate, 'endDate': formattedDate},
        );
        final List<dynamic> allStaff = staffRes.data['data'] ?? [];
        for (final record in allStaff) {
          final recordProjectId = record['project']?['id']?.toString() ??
              record['projectId']?.toString();
          if (recordProjectId == projectId) {
            final status = record['status']?.toString().toUpperCase() ?? 'PRESENT';
            if (!['ABSENT', 'ON_LEAVE', 'LEAVE'].contains(status)) {
              staffPresent++;
            }
          }
        }
      } catch (_) {}

      if (mounted) {
        setState(() {
          _workers = workersPresent;
          _staff = staffPresent;
        });
      }
    } finally {
      if (mounted) setState(() => _isLoadingAttendance = false);
    }
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      firstDate: DateTime(DateTime.now().year - 3),
      lastDate: DateTime(DateTime.now().year + 5),
      initialDate: _selectedDate,
    );
    if (picked != null) {
      setState(() {
        _selectedDate = picked;
        _dateController.text = DateFormat("dd/MM/yyyy").format(picked);
      });
      await _loadAttendanceSummary();
    }
  }

  Future<void> _pickImage() async {
    final XFile? image = await _picker.pickImage(source: ImageSource.camera);
    if (image != null) setState(() => _selectedImages.add(File(image.path)));
  }

  Future<void> _pickDocument() async {
    FilePickerResult? result = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['pdf', 'doc', 'docx', 'txt']);
    if (result != null && result.files.single.path != null) {
      setState(() => _selectedDocuments.add(File(result.files.single.path!)));
    }
  }

  void _addCompletedSubtask() => setState(() => _completedSubtasks.add(TextEditingController()));
  void _removeCompletedSubtask(int index) => setState(() { if (_completedSubtasks.length > 1) { _completedSubtasks[index].dispose(); _completedSubtasks.removeAt(index); } });
  void _addMaterialRow() => setState(() => _materials.add(_MaterialRow()));
  void _removeMaterialRow(int idx) => setState(() { if (_materials.length > 1) { _materials[idx].dispose(); _materials.removeAt(idx); } });
  void _addEquipmentRow() => setState(() => _equipments.add(_EquipmentRow()));
  void _removeEquipmentRow(int idx) => setState(() { if (_equipments.length > 1) { _equipments[idx].dispose(); _equipments.removeAt(idx); } });
  void _addSubcontractorRow() => setState(() => _subcontractors.add(_SubcontractorRow()));
  void _removeSubcontractorRow(int idx) => setState(() { if (_subcontractors.length > 1) { _subcontractors[idx].dispose(); _subcontractors.removeAt(idx); } });

  Map<String, dynamic> _buildPayload() {
    final safeDate = DateTime.utc(_selectedDate.year, _selectedDate.month, _selectedDate.day, 12);

    String combinedCompletedWork = _completedTask ?? '';
    if (_completedTaskPercent.text.trim().isNotEmpty) {
       combinedCompletedWork += " (${_completedTaskPercent.text.trim()}%)";
    }
    
    final validSubtasks = _completedSubtasks.map((c) => c.text.trim()).where((t) => t.isNotEmpty).toList();
    if (validSubtasks.isNotEmpty) {
       combinedCompletedWork += " Subtasks: ${validSubtasks.join(', ')}";
    }

    final pendingAndNextDay = _nextDayPlanAndPendingController.text.trim();
    String combinedNextDayNotes = pendingAndNextDay;
    if (_nextDayTask != null && _nextDayTask!.trim().isNotEmpty) {
      combinedNextDayNotes = "Task: $_nextDayTask${pendingAndNextDay.isNotEmpty ? '\n$pendingAndNextDay' : ''}";
    }

    final qualityText = _noQualityIssues
        ? 'No quality issues reported'
        : _qualityAndIssuesController.text.trim();

    return {
      'projectId': _selectedProjectId,
      'date': safeDate.toIso8601String(),
      'weather': _selectedWeather,
      'workDescription': _descriptionController.text.trim(),
      'completedWork': combinedCompletedWork, 
      'pendingWork': pendingAndNextDay,
      'challenges': _challengesController.text.trim(),
      'safetyObservations': _safetyObservationsController.text.trim(),
      'qualityChecks': qualityText,
      'issuesFound': _noQualityIssues ? 'None' : qualityText,
      'nextDayPlan': combinedNextDayNotes,
      
      'totalWorkers': _total,
      'workersPresent': _workers,
      'staffPresent': _staff,
      
      'supervisorPresent': true,
      'siteVisitors': _selectedVisitor == null || _selectedVisitor!.trim().isEmpty ? [] : [{'name': _selectedVisitor}],
      'equipmentUsage': _equipments
          .where((e) => (e.equipmentName ?? '').trim().isNotEmpty)
          .map((e) => {
            'name': e.equipmentName,
            'quantity': e.qty,
            'hours': int.tryParse(e.hoursUsed.text.trim()) ?? 0,
            'rate': 0,
            'cost': 0,
          }).toList(),
      'subcontractorDetails': _subcontractors
          .where((s) => (s.name ?? '').trim().isNotEmpty || s.notesController.text.trim().isNotEmpty)
          .map((s) => {
            'id': s.id,
            'name': s.name ?? '',
            'workers': int.tryParse(s.workersController.text.trim()) ?? 0,
            'workDone': s.notesController.text.trim(),
            'notes': s.notesController.text.trim(),
          }).toList(),
      'nextDayPlanning': { 'description': combinedNextDayNotes, 'workers': _workers + _staff },
      'materialsConsumed': _materials
          .where((m) => m.materialId != null && m.qty > 0) 
          .map((m) => {'materialId': m.materialId, 'quantity': m.qty, 'unit': m.unit, 'remarks': 'Consumed via DPR'}).toList(),
    };
  }

  Future<void> _submitDPR() async {
    if (_isSubmitting) return;
    if (_selectedProjectId == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Please select a project')));
      return;
    }
    setState(() => _isSubmitting = true);

    try {
      final payload = _buildPayload(); 
      final createdDpr = await ref.read(dprControllerProvider.notifier).createDPR(payload);
        
      if (_selectedImages.isNotEmpty) {
        for (var imageFile in _selectedImages) {
          final ext = imageFile.path.toLowerCase();
          if (ext.endsWith('.jpg') || ext.endsWith('.jpeg') || ext.endsWith('.png')) {
            await ref.read(dprControllerProvider.notifier).uploadDPRPhoto(
              dprId: createdDpr.id, file: imageFile, title: "Progress Photo"
            );
          }
        }
      }

      if (_selectedDocuments.isNotEmpty) {
        for (var docFile in _selectedDocuments) {
          // Future Document API endpoint 
        }
      }

      if (!mounted) return;
      ref.invalidate(dprControllerProvider);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('DPR Created Successfully!'), backgroundColor: Colors.green));
      Navigator.of(context).pop(); 
    } catch (e) {
      if (!mounted) return;
      String message = 'Failed to create DPR';
      if (e is DioException) message = e.response?.data['message']?.toString() ?? message;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message), backgroundColor: Colors.red));
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final projectsAsync = ref.watch(projectsProvider);
    final usersAsync = ref.watch(projectUsersProvider(_selectedProjectId)); 
    final materialsAsync = ref.watch(materialsProvider(_selectedProjectId));
    final equipmentAsync = ref.watch(equipmentProvider(_selectedProjectId));
    final vendorsAsync = ref.watch(vendorsProvider(_selectedProjectId));
    final tasksAsync = ref.watch(tasksProvider(_selectedProjectId));

    return Scaffold(
      backgroundColor: AppColors.white,
      appBar: AppBar(
        backgroundColor: AppColors.white, elevation: 0, centerTitle: true,
        leading: IconButton(icon: const Icon(Icons.arrow_back, color: AppColors.textDark), onPressed: () => Navigator.pop(context)),
        title: const Text("Create DPR", style: TextStyle(color: AppColors.textDark, fontWeight: FontWeight.bold, fontSize: 18)),
      ),
      body: SingleChildScrollView(
        controller: widget.scrollController,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _label("DPR Date"), _dateField(), const SizedBox(height: 14),
              _label("Assigned Project"),
              projectsAsync.when(
                data: (projects) => _dropdown(
                  value: projects.any((p) => p['id'] == _selectedProjectId) ? projects.firstWhere((p) => p['id'] == _selectedProjectId)['name'] : null,
                  hint: "Select Project", items: projects.map((p) => p['name'].toString()).toList(),
                  onChanged: (val) {
                    if (val != null) {
                      final selected = projects.firstWhere((p) => p['name'] == val);
                      setState(() {
                        _selectedProjectId = selected['id']; _completedTask = null; _nextDayTask = null;
                        for (final s in _subcontractors) { s.id = null; s.name = null; }
                        _completedSubtasks.clear(); _completedSubtasks.add(TextEditingController());
                      });
                      _loadAttendanceSummary();
                    }
                  },
                ),
                loading: () => const LinearProgressIndicator(), error: (err, _) => _dropdown(value: null, hint: "Error loading projects", items: [], onChanged: (v){}),
              ),
              const SizedBox(height: 14),

              Row(
                children: [
                  Expanded(child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _label("Project Manager"),
                       usersAsync.when(
                         data: (users) => _dropdown(
                           value: users.any((u) => u['id'] == _selectedManagerId) ? users.firstWhere((u) => u['id'] == _selectedManagerId)['name'] : null,
                           hint: _selectedProjectId == null ? "Select project first" : "Manager",
                           items: users.map((u) => u['name'].toString()).toList(),
                           onChanged: (val) { if (val != null) setState(() => _selectedManagerId = users.firstWhere((u) => u['name'] == val)['id']); },
                         ),
                         loading: () => const LinearProgressIndicator(), error: (_, __) => _dropdown(value: null, hint: "Error", items: [], onChanged: (v){}),
                       ),
                    ],
                  )),
                  const SizedBox(width: 12),
                  Expanded(child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _label("Site Engineer"),
                      usersAsync.when(
                         data: (users) => _dropdown(
                           value: users.any((u) => u['id'] == _selectedEngineerId) ? users.firstWhere((u) => u['id'] == _selectedEngineerId)['name'] : null,
                           hint: _selectedProjectId == null ? "Select project first" : "Engineer",
                           items: users.map((u) => u['name'].toString()).toList(),
                           onChanged: (val) { if (val != null) setState(() => _selectedEngineerId = users.firstWhere((u) => u['name'] == val)['id']); },
                         ),
                         loading: () => const LinearProgressIndicator(), error: (_, __) => _dropdown(value: null, hint: "Error", items: [], onChanged: (v){}),
                       ),
                    ],
                  ))
                ],
              ),
              const SizedBox(height: 14),

              _label("Site Visitor"), _textField(TextEditingController(text: _selectedVisitor), hint: "Enter Visitor Name (Optional)", onChanged: (v) => _selectedVisitor = v),
              const SizedBox(height: 18), _label("Weather"), _weatherChips(), const SizedBox(height: 20),

              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _sectionTitle("Attendance (Auto-Synced)"),
                  Text(
                    "Total: $_total",
                    style: const TextStyle(color: AppColors.primaryBlue, fontWeight: FontWeight.w700, fontSize: 12),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.primaryBlue.withOpacity(0.04),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.primaryBlue.withOpacity(0.25)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_isLoadingAttendance)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 10),
                        child: LinearProgressIndicator(minHeight: 2),
                      ),
                    Row(
                      children: [
                        Expanded(
                          child: _attendanceBadge(
                            label: "Workers",
                            count: _workers,
                            icon: Icons.engineering_outlined,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _attendanceBadge(
                            label: "Staff",
                            count: _staff,
                            icon: Icons.badge_outlined,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            _total == 0
                                ? "No attendance logged for this date yet"
                                : "Synced from Muster Roll & Staff Punch-in",
                            style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
                          ),
                        ),
                        if (_selectedProjectId != null)
                          TextButton.icon(
                            onPressed: () async {
                              await Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => MarkAttendanceScreen(projectId: _selectedProjectId!),
                                ),
                              );
                              await _loadAttendanceSummary();
                            },
                            icon: const Icon(Icons.open_in_new, size: 15),
                            label: const Text("View / Mark Attendance", style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              _sectionTitle("Work Details"),
              _label("Work Description"), _textArea(_descriptionController, hint: "Detailed description of work done today..."), const SizedBox(height: 16),
              _label("Challenges / Roadblocks"), _textArea(_challengesController, hint: "Any challenges or hindrances faced today..."), const SizedBox(height: 20),
              
              _sectionTitle("Tasks completed"),
              Row(
                children: [
                  Expanded(
                    flex: 4, 
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start, 
                      children: [
                        _label("Task Name", pad: 6), 
                        tasksAsync.when(
                          data: (List<Task> tasks) {
                            if (_selectedProjectId == null) return _dropdown(value: null, hint: "Select a project first", items: [], onChanged: (v) {});
                            return _dropdown(
                               value: _completedTask, hint: "Select Task", items: tasks.where((t) => t.title.trim().isNotEmpty).map((t) => t.title).toList(),
                               onChanged: (val) {
                                  if (val == null) return;
                                  setState(() {
                                     _completedTask = val; _completedSubtasks.clear(); 
                                     final selectedTask = tasks.firstWhere((t) => t.title == val);
                                     if (selectedTask.subtasks != null && selectedTask.subtasks!.isNotEmpty) {
                                        for (var sub in selectedTask.subtasks!) {
                                           String subTitle = '';
                                           try { subTitle = (sub as dynamic).name ?? ''; } catch (_) {}
                                           if (subTitle.isEmpty) { try { subTitle = (sub as dynamic).title ?? ''; } catch (_) {} }
                                           if (subTitle.isEmpty) { try { subTitle = (sub as dynamic).description ?? ''; } catch (_) {} }
                                           if (subTitle.isEmpty) { try { subTitle = (sub as dynamic).subtaskName ?? ''; } catch (_) {} }
                                           if (subTitle.trim().isNotEmpty) { _completedSubtasks.add(TextEditingController(text: subTitle.trim())); }
                                        }
                                     } 
                                     if (_completedSubtasks.isEmpty) { _completedSubtasks.add(TextEditingController()); }
                                  });
                               }
                            );
                          },
                          loading: () => const LinearProgressIndicator(), error: (_, __) => _dropdown(value: null, hint: "API Error", items: [], onChanged: (v) {}),
                        )
                      ]
                    )
                  ),
                  const SizedBox(width: 10), Expanded(flex: 2, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [_label("%", pad: 6), _textField(_completedTaskPercent, hint: "%")])),
                ],
              ),

              Column(
                children: List.generate(_completedSubtasks.length, (i) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      children: [
                        SizedBox(width: 75, child: Text("Subtask ${i + 1}", style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13))),
                        Expanded(child: _textField(_completedSubtasks[i], hint: "Subtask name")),
                        const SizedBox(width: 8),
                        InkWell(
                          onTap: () => _removeCompletedSubtask(i),
                          child: Container(padding: const EdgeInsets.all(8), decoration: BoxDecoration(color: AppColors.alertRed.withOpacity(0.12), shape: BoxShape.circle), child: const Icon(Icons.remove, color: AppColors.alertRed, size: 18)),
                        ),
                      ],
                    ),
                  );
                }),
              ),
              _addDashedButton(_addCompletedSubtask), const SizedBox(height: 20),
              
              _sectionTitle("Site Observations"),
              _label("Safety Observations"), _textArea(_safetyObservationsController, hint: "Any safety notes or violations..."), const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _label("Quality & Site Issues", pad: 0),
                  FilterChip(
                    label: const Text("No Issues", style: TextStyle(fontSize: 12)),
                    selected: _noQualityIssues,
                    selectedColor: Colors.green.withOpacity(0.15),
                    checkmarkColor: Colors.green.shade700,
                    onSelected: (val) => setState(() {
                      _noQualityIssues = val;
                      if (val) _qualityAndIssuesController.clear();
                    }),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (!_noQualityIssues)
                _textArea(_qualityAndIssuesController, hint: "Quality checks performed & any defects or issues found...")
              else
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: Colors.green.withOpacity(0.08),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.green.withOpacity(0.3)),
                  ),
                  child: Text(
                    "Marked as No Quality / Site Issues",
                    style: TextStyle(color: Colors.green.shade800, fontSize: 13, fontWeight: FontWeight.w500),
                  ),
                ),
              const SizedBox(height: 20),

              _sectionTitle("Add Materials Consumed"), const SizedBox(height: 10),
              Column(
                children: List.generate(_materials.length, (idx) {
                  final row = _materials[idx];
                  final exceedsStock = row.availableStock != null && row.qty > row.availableStock!;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              flex: 4,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (idx == 0) _label("Material Name", pad: 6),
                                  materialsAsync.when(
                                    data: (mats) => _dropdown(
                                      value: row.materialName,
                                      hint: _selectedProjectId == null ? "Select project first" : "Select",
                                      emptyText: "No materials in project stock",
                                      items: mats.map((m) => m['name'].toString()).toList(),
                                      onChanged: (v) {
                                        if (v != null) {
                                          final selected = mats.firstWhere((m) => m['name'] == v);
                                          setState(() {
                                            row.materialName = v;
                                            row.materialId = selected['id']?.toString();
                                            row.unit = selected['unit']?.toString() ?? 'Nos';
                                            row.availableStock = (selected['quantityAvailable'] as num?)?.toDouble();
                                          });
                                        }
                                      },
                                    ),
                                    loading: () => const LinearProgressIndicator(),
                                    error: (err, _) => _dropdown(value: null, hint: "API Error", items: [], onChanged: (v) {}),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              flex: 3,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (idx == 0) _label("Quantity (${row.unit})", pad: 6),
                                  _decimalCounter(
                                    controller: row.qtyController,
                                    value: row.qty,
                                    onChanged: (v) => setState(() => row.qty = v),
                                  ),
                                ],
                              ),
                            ),
                            if (idx > 0)
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: IconButton(
                                  icon: const Icon(Icons.delete_outline, color: AppColors.alertRed),
                                  onPressed: () => _removeMaterialRow(idx),
                                ),
                              ),
                          ],
                        ),
                        if (row.availableStock != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 4, left: 2),
                            child: Text(
                              exceedsStock
                                  ? "Available: ${_formatQty(row.availableStock!)} ${row.unit} (Exceeds available stock!)"
                                  : "Available: ${_formatQty(row.availableStock!)} ${row.unit}",
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: exceedsStock ? AppColors.alertRed : AppColors.primaryBlue,
                              ),
                            ),
                          ),
                      ],
                    ),
                  );
                }),
              ),
              _addDashedButton(_addMaterialRow, label: "Add Material (+)"), const SizedBox(height: 20),

              _sectionTitle("Add Equipments"), const SizedBox(height: 8),
              ..._equipments.asMap().entries.map((entry) {
                final idx = entry.key; final row = entry.value;
                return Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.grey.shade300),
                    color: Colors.grey.shade50,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(child: _label("Equipment Name", pad: 6)),
                          if (idx > 0)
                            InkWell(
                              onTap: () => _removeEquipmentRow(idx),
                              child: const Icon(Icons.delete_outline, color: AppColors.alertRed, size: 20),
                            ),
                        ],
                      ),
                      equipmentAsync.when(
                        data: (equip) => _dropdown(
                          value: row.equipmentName,
                          hint: _selectedProjectId == null ? "Select project first" : "Select Equipment",
                          emptyText: "No active equipment assigned to this project",
                          items: equip.map((e) => e['name'].toString()).toList(),
                          onChanged: (v) {
                            if (v != null) {
                              setState(() {
                                row.equipmentName = v;
                                row.equipmentId = equip.firstWhere((e) => e['name'] == v)['id']?.toString();
                              });
                            }
                          },
                        ),
                        loading: () => const LinearProgressIndicator(),
                        error: (_, __) => _dropdown(value: null, hint: "API Error", items: [], onChanged: (v) {}),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _label("Qty", pad: 6),
                                _counter(value: row.qty, onChanged: (v) => setState(() => row.qty = v)),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _label("Hrs. Used", pad: 6),
                                _textField(row.hoursUsed, hint: "0", isNumber: true),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              }),
              _addDashedButton(_addEquipmentRow, label: "Add Equipment (+)"), const SizedBox(height: 20),

              _sectionTitle("Sub-contractor Details"), const SizedBox(height: 8),
              ..._subcontractors.asMap().entries.map((entry) {
                final idx = entry.key; final row = entry.value;
                return Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.grey.shade300),
                    color: Colors.grey.shade50,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(child: _label("Sub-contractor ${idx + 1}", pad: 6)),
                          if (idx > 0)
                            InkWell(
                              onTap: () => _removeSubcontractorRow(idx),
                              child: const Icon(Icons.delete_outline, color: AppColors.alertRed, size: 20),
                            ),
                        ],
                      ),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            flex: 3,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _label("Name", pad: 6),
                                vendorsAsync.when(
                                  data: (vendors) => _dropdown(
                                    value: row.name,
                                    hint: _selectedProjectId == null ? "Select project first" : "Select",
                                    emptyText: "No sub-contractors assigned",
                                    items: vendors.map((v) => v['name'].toString()).toList(),
                                    onChanged: (v) {
                                      if (v != null) {
                                        setState(() {
                                          row.name = v;
                                          row.id = vendors.firstWhere((ven) => ven['name'] == v)['id']?.toString();
                                        });
                                      }
                                    },
                                  ),
                                  loading: () => const LinearProgressIndicator(),
                                  error: (_, __) => _dropdown(value: null, hint: "API Error", items: [], onChanged: (v) {}),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            flex: 2,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _label("Manpower Count", pad: 6),
                                _textField(row.workersController, hint: "0", isNumber: true),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      _label("Work / Notes", pad: 6),
                      _textArea(row.notesController, hint: "Work executed / notes..."),
                    ],
                  ),
                );
              }),
              _addDashedButton(_addSubcontractorRow, label: "+ Add Sub-contractor"), const SizedBox(height: 20),

              _label("Upload Site Photos"), const SizedBox(height: 8), _photoGrid(), const SizedBox(height: 16),
              _label("Upload Documents"), const SizedBox(height: 8), _documentGrid(), const SizedBox(height: 20),
              
              _sectionTitle("Next Day Plan & Pending Work"), _label("Task Name"),
              tasksAsync.when(
                data: (List<Task> tasks) {
                  if (_selectedProjectId == null) return _dropdown(value: null, hint: "Select a project first", items: [], onChanged: (v) {});
                  return _dropdown(
                     value: _nextDayTask, hint: "Select Task", items: tasks.where((t) => t.title.trim().isNotEmpty).map((t) => t.title).toList(),
                     onChanged: (v) => setState(() => _nextDayTask = v),
                  );
                },
                loading: () => const LinearProgressIndicator(), error: (_, __) => _dropdown(value: null, hint: "API Error", items: [], onChanged: (v) {}),
              ),
              const SizedBox(height: 12), _label("Next Day Plan & Pending Work"), _textArea(_nextDayPlanAndPendingController, hint: "Work left pending and plan for tomorrow..."), const SizedBox(height: 30),
              
              SizedBox(
                width: double.infinity, height: 50,
                child: ElevatedButton(
                  onPressed: _isSubmitting ? null : _submitDPR,
                  style: ElevatedButton.styleFrom(backgroundColor: AppColors.primaryBlue, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26))),
                  child: _isSubmitting ? const CircularProgressIndicator(color: Colors.white) : const Text("Submit DPR", style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
                ),
              ),
              const SizedBox(height: 20),
            ],
          ),
        ),
      ),
    );
  }

  // --- REUSABLE UI ELEMENTS ---
  Widget _attendanceBadge({required String label, required int count, required IconData icon}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.primaryBlue.withOpacity(0.2)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: AppColors.primaryBlue),
          const SizedBox(width: 8),
          Text(
            "$label: ",
            style: const TextStyle(fontSize: 13, color: Colors.black54, fontWeight: FontWeight.w500),
          ),
          Text(
            "$count",
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: AppColors.textDark),
          ),
        ],
      ),
    );
  }

  String _formatQty(double val) => val == val.roundToDouble() ? val.toInt().toString() : val.toStringAsFixed(2);

  Widget _addDashedButton(VoidCallback onTap, {String? label}) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(10),
    child: DottedBox(
      height: 44,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.add_circle_outline, color: AppColors.primaryBlue, size: 20),
          if (label != null) ...[
            const SizedBox(width: 6),
            Text(label, style: const TextStyle(color: AppColors.primaryBlue, fontWeight: FontWeight.w600, fontSize: 13)),
          ],
        ],
      ),
    ),
  );
  
  Widget _photoGrid() => SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [InkWell(onTap: _pickImage, child: DottedBox(height: 90, width: 90, child: Icon(Icons.add_a_photo_outlined, color: AppColors.primaryBlue.withOpacity(0.6), size: 28))), ..._selectedImages.asMap().entries.map((e) => Padding(padding: const EdgeInsets.only(left: 12), child: Stack(children: [ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.file(e.value, height: 90, width: 90, fit: BoxFit.cover)), Positioned(top: 4, right: 4, child: InkWell(onTap: () => setState(() => _selectedImages.removeAt(e.key)), child: const CircleAvatar(radius: 10, backgroundColor: Colors.red, child: Icon(Icons.close, size: 12, color: Colors.white))))])))]));
  
  Widget _documentGrid() => SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [InkWell(onTap: _pickDocument, child: DottedBox(height: 90, width: 90, child: Icon(Icons.add_circle_outline, color: AppColors.primaryBlue.withOpacity(0.6), size: 28))), ..._selectedDocuments.asMap().entries.map((e) { final fileName = e.value.path.split('/').last; return Padding(padding: const EdgeInsets.only(left: 12), child: Stack(children: [Container(height: 90, width: 90, decoration: BoxDecoration(color: Colors.grey.shade100, borderRadius: BorderRadius.circular(10), border: Border.all(color: Colors.grey.shade300)), child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [const Icon(Icons.picture_as_pdf, color: Colors.redAccent, size: 30), const SizedBox(height: 8), Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: Text(fileName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10, color: Colors.black87)))])), Positioned(top: 4, right: 4, child: InkWell(onTap: () => setState(() => _selectedDocuments.removeAt(e.key)), child: const CircleAvatar(radius: 10, backgroundColor: Colors.red, child: Icon(Icons.close, size: 12, color: Colors.white))))])); })]));
  
  Widget _label(String t, {double pad = 8}) => Padding(padding: EdgeInsets.only(bottom: pad), child: Text(t, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.black87)));
  Widget _sectionTitle(String t) => Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(t, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)));
  Widget _dateField() => InkWell(onTap: _pickDate, child: Container(height: 48, padding: const EdgeInsets.symmetric(horizontal: 12), decoration: BoxDecoration(border: Border.all(color: AppColors.primaryBlue.withOpacity(0.4)), borderRadius: BorderRadius.circular(10)), child: Row(children: [Expanded(child: Text(_dateController.text.isEmpty ? "DD/MM/YYYY" : _dateController.text, style: const TextStyle(color: Colors.black87))), Icon(Icons.calendar_today_outlined, size: 20, color: AppColors.primaryBlue.withOpacity(0.7))])));
  
  Widget _dropdown({required String? value, required String hint, required List<String> items, required ValueChanged<String?> onChanged, String emptyText = "No data found"}) {
      if (items.isEmpty) {
        return Container(height: 48, padding: const EdgeInsets.symmetric(horizontal: 12), decoration: BoxDecoration(border: Border.all(color: Colors.grey.shade300), borderRadius: BorderRadius.circular(10), color: Colors.grey.shade50), child: Align(alignment: Alignment.centerLeft, child: Text(emptyText, style: TextStyle(color: Colors.grey.shade500, fontSize: 13))));
      }
      return Container(height: 48, padding: const EdgeInsets.symmetric(horizontal: 12), decoration: BoxDecoration(border: Border.all(color: AppColors.primaryBlue.withOpacity(0.4)), borderRadius: BorderRadius.circular(10)), child: DropdownButtonHideUnderline(child: DropdownButton<String>(value: items.contains(value) ? value : null, isExpanded: true, hint: Text(hint, style: const TextStyle(color: Colors.black54, fontSize: 13)), icon: Icon(Icons.keyboard_arrow_down, color: AppColors.primaryBlue.withOpacity(0.7)), items: items.map((e) => DropdownMenuItem(value: e, child: Text(e, style: const TextStyle(fontSize: 13)))).toList(), onChanged: onChanged)));
    }
  
  Widget _textField(TextEditingController c, {String? hint, Function(String)? onChanged, bool isNumber = false}) => SizedBox(height: 48, child: TextFormField(controller: c, onChanged: onChanged, keyboardType: (hint == "%" || isNumber) ? TextInputType.number : TextInputType.text, decoration: InputDecoration(hintText: hint, hintStyle: const TextStyle(fontSize: 13, color: Colors.black38), contentPadding: const EdgeInsets.symmetric(horizontal: 12), enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: AppColors.primaryBlue.withOpacity(0.4))), focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.primaryBlue)))));
  Widget _textArea(TextEditingController c, {String? hint}) => TextFormField(controller: c, minLines: 3, maxLines: 5, decoration: InputDecoration(hintText: hint, hintStyle: const TextStyle(fontSize: 13, color: Colors.black38), contentPadding: const EdgeInsets.all(12), enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: AppColors.primaryBlue.withOpacity(0.4))), focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.primaryBlue))));
  
  Widget _weatherChips() {
    final opts = [{"l": "Sunny", "i": Icons.wb_sunny_outlined}, {"l": "Cloudy", "i": Icons.cloud_outlined}, {"l": "Rainy", "i": Icons.beach_access_outlined}];
    return Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: opts.map((opt) {
      final isSel = _selectedWeather == opt["l"];
      return InkWell(onTap: () => setState(() => _selectedWeather = opt["l"] as String), borderRadius: BorderRadius.circular(20), child: Container(width: 105, padding: const EdgeInsets.symmetric(vertical: 10), decoration: BoxDecoration(color: isSel ? AppColors.primaryBlue.withOpacity(0.1) : Colors.transparent, borderRadius: BorderRadius.circular(20), border: Border.all(color: isSel ? AppColors.primaryBlue : Colors.grey.shade300)), child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [Text(opt["l"] as String, style: TextStyle(color: isSel ? AppColors.primaryBlue : Colors.grey, fontWeight: FontWeight.bold, fontSize: 13)), const SizedBox(width: 6), Icon(opt["i"] as IconData, size: 16, color: isSel ? AppColors.primaryBlue : Colors.grey)])));
    }).toList());
  }
  
  Widget _counter({required int value, required ValueChanged<int> onChanged}) => Container(height: 48, decoration: BoxDecoration(border: Border.all(color: AppColors.primaryBlue.withOpacity(0.4)), borderRadius: BorderRadius.circular(10)), child: Row(children: [IconButton(onPressed: () => value > 0 ? onChanged(value - 1) : null, icon: Icon(Icons.remove_circle_outline, color: AppColors.primaryBlue.withOpacity(0.7), size: 20)), Expanded(child: Center(child: Text("$value", style: const TextStyle(fontWeight: FontWeight.bold)))), IconButton(onPressed: () => onChanged(value + 1), icon: Icon(Icons.add_circle_outline, color: AppColors.primaryBlue.withOpacity(0.7), size: 20))]));

  Widget _decimalCounter({
    required TextEditingController controller,
    required double value,
    required ValueChanged<double> onChanged,
  }) {
    return Container(
      height: 48,
      decoration: BoxDecoration(
        border: Border.all(color: AppColors.primaryBlue.withOpacity(0.4)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          IconButton(
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32),
            onPressed: () {
              final next = (value - 1).clamp(0.0, double.infinity);
              controller.text = _formatQty(next);
              onChanged(next);
            },
            icon: Icon(Icons.remove_circle_outline, color: AppColors.primaryBlue.withOpacity(0.7), size: 20),
          ),
          Expanded(
            child: TextFormField(
              controller: controller,
              textAlign: TextAlign.center,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              decoration: const InputDecoration(
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.zero,
              ),
              onChanged: (text) {
                final parsed = double.tryParse(text.trim()) ?? 0.0;
                onChanged(parsed < 0 ? 0.0 : parsed);
              },
            ),
          ),
          IconButton(
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32),
            onPressed: () {
              final next = value + 1;
              controller.text = _formatQty(next);
              onChanged(next);
            },
            icon: Icon(Icons.add_circle_outline, color: AppColors.primaryBlue.withOpacity(0.7), size: 20),
          ),
        ],
      ),
    );
  }
}

class _MaterialRow {
  String? materialId, materialName;
  String unit = 'Nos';
  double? availableStock;
  double qty = 0.0;
  final TextEditingController qtyController = TextEditingController(text: '0');
  void dispose() => qtyController.dispose();
}
class _EquipmentRow { String? equipmentId, equipmentName; int qty = 0; final TextEditingController hoursUsed = TextEditingController(); void dispose() => hoursUsed.dispose(); }
class _SubcontractorRow {
  String? id, name;
  final TextEditingController workersController = TextEditingController(text: '0');
  final TextEditingController notesController = TextEditingController();
  void dispose() {
    workersController.dispose();
    notesController.dispose();
  }
}
class DottedBox extends StatelessWidget { final Widget child; final double? height, width; const DottedBox({super.key, required this.child, this.height, this.width}); @override Widget build(BuildContext context) { return CustomPaint(painter: _DottedPainter(), child: Container(height: height, width: width, alignment: Alignment.center, child: child)); } }
class _DottedPainter extends CustomPainter { @override void paint(Canvas canvas, Size size) { final paint = Paint()..color = AppColors.primaryBlue.withOpacity(0.5)..strokeWidth = 1.2..style = PaintingStyle.stroke; final path = Path()..addRRect(RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, size.width, size.height), const Radius.circular(10))); double dashWidth = 6, dashSpace = 4, distance = 0; final dashedPath = Path(); for (final m in path.computeMetrics()) { while (distance < m.length) { dashedPath.addPath(m.extractPath(distance, distance + dashWidth), Offset.zero); distance += dashWidth + dashSpace; } } canvas.drawPath(dashedPath, paint); } @override bool shouldRepaint(covariant CustomPainter oldDelegate) => false; }