import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:dio/dio.dart';

import 'package:construction_erp/core/services/app_colors.dart';
import 'package:construction_erp/controllers/core_providers.dart';
import 'package:construction_erp/controllers/timeline/timeline_controller.dart';

class _PhaseVersionData {
  final TextEditingController titleController = TextEditingController();
  final TextEditingController startDateController = TextEditingController();
  final TextEditingController endDateController = TextEditingController();
  final TextEditingController weightageController =
      TextEditingController(text: '100');
  final TextEditingController notesController = TextEditingController();

  DateTime? startDate;
  DateTime? endDate;

  void dispose() {
    titleController.dispose();
    startDateController.dispose();
    endDateController.dispose();
    weightageController.dispose();
    notesController.dispose();
  }
}

class CreateTimelineScreen extends ConsumerStatefulWidget {
  final String projectId;

  const CreateTimelineScreen({
    super.key,
    required this.projectId,
  });

  @override
  ConsumerState<CreateTimelineScreen> createState() =>
      _CreateTimelineScreenState();
}

class _CreateTimelineScreenState extends ConsumerState<CreateTimelineScreen> {
  final _timelineNameController =
      TextEditingController(text: 'Master Project Schedule');
  final _timelineDescController = TextEditingController();
  final _startDateController = TextEditingController();
  final _endDateController = TextEditingController();

  DateTime? _startDate;
  DateTime? _endDate;
  String? _projectName;
  bool _autoDistribute = true;
  bool _isSubmitting = false;

  List<Map<String, dynamic>> _approvers = [];
  bool _isLoadingApprovers = true;
  String? _selectedApproverId;

  final List<_PhaseVersionData> _phases = [_PhaseVersionData()];

  @override
  void initState() {
    super.initState();
    _loadInitialContext();
  }

  @override
  void dispose() {
    _timelineNameController.dispose();
    _timelineDescController.dispose();
    _startDateController.dispose();
    _endDateController.dispose();
    for (final p in _phases) {
      p.dispose();
    }
    super.dispose();
  }

  Future<void> _loadInitialContext() async {
    final dioClient = ref.read(dioClientProvider);

    // 1. Pre-fill Project dates & Master Timeline Name
    try {
      final projRes = await dioClient.dio.get('/projects/${widget.projectId}');
      final proj = projRes.data['data'] as Map<String, dynamic>?;
      if (proj != null && mounted) {
        final startStr = proj['startDate']?.toString();
        final endStr = proj['endDate']?.toString();
        final parsedStart =
            startStr != null ? DateTime.tryParse(startStr) : null;
        final parsedEnd = endStr != null ? DateTime.tryParse(endStr) : null;

        setState(() {
          _projectName = proj['name']?.toString();
          if (parsedStart != null) {
            _startDate = parsedStart;
            _startDateController.text =
                DateFormat('yyyy-MM-dd').format(parsedStart);
          }
          if (parsedEnd != null) {
            _endDate = parsedEnd;
            _endDateController.text =
                DateFormat('yyyy-MM-dd').format(parsedEnd);
          }
          if (parsedStart != null && parsedEnd != null) {
            _timelineNameController.text =
                '${parsedStart.year}–${parsedEnd.year} Master Plan';
          } else if (_projectName != null && _projectName!.isNotEmpty) {
            _timelineNameController.text = '$_projectName Master Schedule';
          }
          if (_phases.length == 1) {
            if (parsedStart != null) {
              _phases[0].startDate = parsedStart;
              _phases[0].startDateController.text =
                  DateFormat('yyyy-MM-dd').format(parsedStart);
            }
            if (parsedEnd != null) {
              _phases[0].endDate = parsedEnd;
              _phases[0].endDateController.text =
                  DateFormat('yyyy-MM-dd').format(parsedEnd);
            }
          }
        });
      }
    } catch (_) {}

    // 2. Load Approvers
    try {
      final usersRes = await dioClient.dio.get(
        '/users',
        queryParameters: {'limit': 100},
      );
      final List<dynamic> rawUsers = usersRes.data['data'] ?? [];
      if (mounted) {
        setState(() {
          _approvers = rawUsers
              .map((u) => Map<String, dynamic>.from(u as Map))
              .where((u) {
            final perms = (u['permissions'] as List?) ?? [];
            final userType = u['userType']?.toString() ?? '';
            return userType == 'COMPANY_ADMIN' ||
                userType == 'SUPER_ADMIN' ||
                perms.contains('TIMELINE_APPROVE') ||
                perms.isEmpty;
          }).toList();
          _isLoadingApprovers = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingApprovers = false);
    }

    _applyEqualDistribution();
  }

  void _applyEqualDistribution() {
    if (!_autoDistribute || _phases.isEmpty) return;
    final equal = 100.0 / _phases.length;
    double running = 0.0;
    for (int i = 0; i < _phases.length; i++) {
      final double val = (i == _phases.length - 1)
          ? double.parse((100.0 - running).toStringAsFixed(2))
          : double.parse(equal.toStringAsFixed(2));
      running += val;
      _phases[i].weightageController.text =
          val == val.roundToDouble() ? val.toInt().toString() : val.toString();
    }
  }

  double get _totalWeightage {
    double sum = 0.0;
    for (final p in _phases) {
      sum += double.tryParse(p.weightageController.text.trim()) ?? 0.0;
    }
    return sum;
  }

  bool get _isWeightage100 => (_totalWeightage - 100.0).abs() <= 0.1;

  void _addPhase() {
    setState(() {
      final phase = _PhaseVersionData();
      if (_startDate != null) {
        phase.startDate = _startDate;
        phase.startDateController.text =
            DateFormat('yyyy-MM-dd').format(_startDate!);
      }
      if (_endDate != null) {
        phase.endDate = _endDate;
        phase.endDateController.text =
            DateFormat('yyyy-MM-dd').format(_endDate!);
      }
      _phases.add(phase);
      _applyEqualDistribution();
    });
  }

  void _removePhase(int index) {
    if (_phases.length <= 1) return;
    setState(() {
      _phases[index].dispose();
      _phases.removeAt(index);
      _applyEqualDistribution();
    });
  }

  Future<void> _pickMasterDate(bool isStart) async {
    final initial = isStart
        ? (_startDate ?? DateTime.now())
        : (_endDate ?? _startDate ?? DateTime.now());
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null) {
      setState(() {
        if (isStart) {
          _startDate = picked;
          _startDateController.text = DateFormat('yyyy-MM-dd').format(picked);
        } else {
          _endDate = picked;
          _endDateController.text = DateFormat('yyyy-MM-dd').format(picked);
        }
      });
    }
  }

  Future<void> _pickPhaseDate(_PhaseVersionData phase, bool isStart) async {
    final minDate = _startDate ?? DateTime(2000);
    final maxDate = _endDate ?? DateTime(2100);
    DateTime initial = isStart
        ? (phase.startDate ?? _startDate ?? DateTime.now())
        : (phase.endDate ?? phase.startDate ?? _endDate ?? DateTime.now());

    if (initial.isBefore(minDate)) initial = minDate;
    if (initial.isAfter(maxDate)) initial = maxDate;

    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: minDate,
      lastDate: maxDate,
    );
    if (picked != null) {
      setState(() {
        if (isStart) {
          phase.startDate = picked;
          phase.startDateController.text =
              DateFormat('yyyy-MM-dd').format(picked);
        } else {
          phase.endDate = picked;
          phase.endDateController.text =
              DateFormat('yyyy-MM-dd').format(picked);
        }
      });
    }
  }

  Future<void> _submit({required String targetStatus}) async {
    if (_isSubmitting) return;

    final name = _timelineNameController.text.trim();
    if (name.isEmpty) {
      _showError('Please enter a Master Timeline Name');
      return;
    }
    if (_startDate == null || _endDate == null) {
      _showError('Please select Master Timeline Start and End dates');
      return;
    }
    if (_startDate!.isAfter(_endDate!)) {
      _showError('Master Start Date cannot be after End Date');
      return;
    }

    final List<Map<String, dynamic>> versionsPayload = [];
    for (int i = 0; i < _phases.length; i++) {
      final p = _phases[i];
      final title = p.titleController.text.trim();
      if (title.isEmpty) {
        _showError('Please enter a title for Phase ${i + 1}');
        return;
      }
      if (p.startDate == null || p.endDate == null) {
        _showError('Please select Start and End dates for Phase ${i + 1}');
        return;
      }
      if (p.startDate!.isAfter(p.endDate!)) {
        _showError('Phase ${i + 1} Start Date cannot be after its End Date');
        return;
      }
      if (p.startDate!.isBefore(_startDate!) || p.endDate!.isAfter(_endDate!)) {
        _showError(
            'Phase ${i + 1} dates must fall within the Master Timeline boundaries');
        return;
      }
      final w = double.tryParse(p.weightageController.text.trim()) ?? 0.0;
      versionsPayload.add({
        'versionNumber': i + 1,
        'title': title,
        'startDate': DateFormat('yyyy-MM-dd').format(p.startDate!),
        'endDate': DateFormat('yyyy-MM-dd').format(p.endDate!),
        'weightage': w,
        if (p.notesController.text.trim().isNotEmpty)
          'changesSummary': p.notesController.text.trim(),
      });
    }

    if (targetStatus == 'PENDING_APPROVAL') {
      if (!_isWeightage100) {
        _showError(
            'Total Phase Weightage must equal 100% before submitting (currently ${_totalWeightage.toStringAsFixed(1)}%)');
        return;
      }
      if (_selectedApproverId == null || _selectedApproverId!.isEmpty) {
        _showError('Please select an Approver before submitting');
        return;
      }
    }

    setState(() => _isSubmitting = true);

    try {
      final payload = {
        'projectId': widget.projectId,
        'name': name,
        if (_timelineDescController.text.trim().isNotEmpty)
          'description': _timelineDescController.text.trim(),
        'startDate': DateFormat('yyyy-MM-dd').format(_startDate!),
        'endDate': DateFormat('yyyy-MM-dd').format(_endDate!),
        'status': targetStatus,
        if (_selectedApproverId != null && _selectedApproverId!.isNotEmpty)
          'approverId': _selectedApproverId,
        'versions': versionsPayload,
      };

      await ref
          .read(timelineControllerProvider.notifier)
          .createTimeline(payload);

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            targetStatus == 'PENDING_APPROVAL'
                ? 'Master Timeline submitted for approval!'
                : 'Master Timeline saved as Draft!',
          ),
          backgroundColor: AppColors.successGreen,
        ),
      );
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      String msg = 'Failed to create Master Timeline';
      if (e is DioException) {
        msg = e.response?.data['message']?.toString() ?? msg;
      }
      _showError(msg);
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  void _showError(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: AppColors.alertRed),
    );
  }

  @override
  Widget build(BuildContext context) {
    final totalWeight = _totalWeightage;
    final isExact100 = _isWeightage100;

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        centerTitle: true,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: AppColors.textDark),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text(
          'Create Master Timeline',
          style: TextStyle(
            color: AppColors.textDark,
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 1. MASTER TIMELINE HEADER
            if (_projectName != null)
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: AppColors.primaryBlue.withOpacity(0.08),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.apartment,
                        size: 16, color: AppColors.primaryBlue),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Project: $_projectName',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppColors.primaryBlue,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

            _sectionHeader('1. Master Timeline Boundaries'),
            const SizedBox(height: 10),
            _fieldLabel('Master Timeline Name *'),
            _textField(_timelineNameController,
                hint: 'e.g., 2026–2041 Master Plan'),
            const SizedBox(height: 12),

            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _fieldLabel('Overall Start Date *'),
                      _dateField(
                        controller: _startDateController,
                        onTap: () => _pickMasterDate(true),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _fieldLabel('Overall End Date *'),
                      _dateField(
                        controller: _endDateController,
                        onTap: () => _pickMasterDate(false),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            _fieldLabel('Description / Scope Summary (Optional)'),
            TextField(
              controller: _timelineDescController,
              maxLines: 2,
              decoration: _inputDecoration(
                  'Major deliverables or baseline assumptions...'),
            ),
            const SizedBox(height: 22),

            // 2. PHASE VERSIONS LIST
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _sectionHeader('2. Phase Versions (${_phases.length})'),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: isExact100
                        ? Colors.green.withOpacity(0.12)
                        : Colors.orange.withOpacity(0.15),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isExact100 ? Colors.green : Colors.orange,
                    ),
                  ),
                  child: Text(
                    'Total Weightage: ${totalWeight.toStringAsFixed(totalWeight == totalWeight.roundToDouble() ? 0 : 1)}%',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: isExact100
                          ? Colors.green.shade800
                          : Colors.orange.shade900,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),

            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Auto-Distribute Equally',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                ),
                Switch(
                  value: _autoDistribute,
                  activeThumbColor: AppColors.primaryBlue,
                  onChanged: (val) {
                    setState(() {
                      _autoDistribute = val;
                      if (val) _applyEqualDistribution();
                    });
                  },
                ),
              ],
            ),
            const SizedBox(height: 8),

            ..._phases.asMap().entries.map((entry) {
              final idx = entry.key;
              final phase = entry.value;
              return Container(
                margin: const EdgeInsets.only(bottom: 14),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.grey.shade50,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.grey.shade300),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: AppColors.primaryBlue.withOpacity(0.1),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            'Phase / Version v${idx + 1}',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: AppColors.primaryBlue,
                            ),
                          ),
                        ),
                        if (_phases.length > 1)
                          IconButton(
                            icon: const Icon(Icons.delete_outline,
                                color: AppColors.alertRed, size: 20),
                            onPressed: () => _removePhase(idx),
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _fieldLabel('Phase Title *'),
                    _textField(
                      phase.titleController,
                      hint: 'e.g., Phase ${idx + 1}: Excavation & Foundation',
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _fieldLabel('Start Date *'),
                              _dateField(
                                controller: phase.startDateController,
                                onTap: () => _pickPhaseDate(phase, true),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _fieldLabel('End Date *'),
                              _dateField(
                                controller: phase.endDateController,
                                onTap: () => _pickPhaseDate(phase, false),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _fieldLabel('Project Contribution Weightage (%) *'),
                    TextField(
                      controller: phase.weightageController,
                      enabled: !_autoDistribute,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (_) => setState(() {}),
                      decoration: _inputDecoration('e.g., 35'),
                    ),
                    const SizedBox(height: 10),
                    _fieldLabel('Phase Scope / Notes (Optional)'),
                    TextField(
                      controller: phase.notesController,
                      maxLines: 2,
                      decoration: _inputDecoration(
                          'What defines completion for this phase...'),
                    ),
                  ],
                ),
              );
            }),

            OutlinedButton.icon(
              onPressed: _addPhase,
              icon: const Icon(Icons.add_circle_outline,
                  color: AppColors.primaryBlue),
              label: const Text(
                'Add Phase / Version (+)',
                style: TextStyle(
                  color: AppColors.primaryBlue,
                  fontWeight: FontWeight.bold,
                ),
              ),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(double.infinity, 46),
                side: const BorderSide(color: AppColors.primaryBlue),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
              ),
            ),
            const SizedBox(height: 22),

            // 3. APPROVER SELECTION & SUBMISSION
            _sectionHeader('3. Approval & Submission'),
            const SizedBox(height: 10),
            _fieldLabel('Select Approver (Required for Submission)'),
            _isLoadingApprovers
                ? const LinearProgressIndicator()
                : Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      border: Border.all(
                          color: AppColors.primaryBlue.withOpacity(0.4)),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: _selectedApproverId,
                        isExpanded: true,
                        hint: const Text('Select Approver',
                            style: TextStyle(fontSize: 13)),
                        items: _approvers.map((u) {
                          return DropdownMenuItem<String>(
                            value: u['id']?.toString(),
                            child: Text(
                              '${u['name'] ?? 'User'} (${u['userType'] ?? 'Staff'})',
                              style: const TextStyle(fontSize: 13),
                            ),
                          );
                        }).toList(),
                        onChanged: (val) =>
                            setState(() => _selectedApproverId = val),
                      ),
                    ),
                  ),
            const SizedBox(height: 24),

            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _isSubmitting
                        ? null
                        : () => _submit(targetStatus: 'DRAFT'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 48),
                      side: const BorderSide(color: AppColors.primaryBlue),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(24)),
                    ),
                    child: const Text(
                      'Save as Draft',
                      style: TextStyle(
                        color: AppColors.primaryBlue,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: ElevatedButton(
                    onPressed: _isSubmitting
                        ? null
                        : () => _submit(targetStatus: 'PENDING_APPROVAL'),
                    style: ElevatedButton.styleFrom(
                      minimumSize: const Size(0, 48),
                      backgroundColor: AppColors.primaryBlue,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(24)),
                    ),
                    child: _isSubmitting
                        ? const SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(
                                color: Colors.white, strokeWidth: 2),
                          )
                        : const Text(
                            'Submit for Approval',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 30),
          ],
        ),
      ),
    );
  }

  Widget _sectionHeader(String title) => Text(
        title,
        style: const TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w800,
          color: AppColors.textDark,
        ),
      );

  Widget _fieldLabel(String label) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(
          label,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: Colors.black87,
          ),
        ),
      );

  InputDecoration _inputDecoration(String hint) => InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(fontSize: 13, color: Colors.black38),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: AppColors.primaryBlue.withOpacity(0.4)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: AppColors.primaryBlue),
        ),
        disabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: Colors.grey.shade300),
        ),
      );

  Widget _textField(TextEditingController ctrl, {required String hint}) =>
      TextField(controller: ctrl, decoration: _inputDecoration(hint));

  Widget _dateField({
    required TextEditingController controller,
    required VoidCallback onTap,
  }) =>
      TextField(
        controller: controller,
        readOnly: true,
        onTap: onTap,
        decoration: _inputDecoration('YYYY-MM-DD').copyWith(
          suffixIcon: const Icon(Icons.calendar_today_outlined,
              size: 18, color: AppColors.primaryBlue),
        ),
      );
}
