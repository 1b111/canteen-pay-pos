// Field agent: where the school is. Location first (the agent is standing at
// the school), then region, sub-region and district. Saved in the same shape
// as the portal's school form, so the school appears on the portal's map.
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../core/models.dart';
import '../core/ug_places.dart';
import '../state/app_state.dart';
import 'agent_screens.dart';
import 'theme.dart';
import 'widgets.dart';

class SchoolDetailsScreen extends StatefulWidget {
  const SchoolDetailsScreen({
    super.key,
    required this.app,
    required this.school,
    this.firstVisit = false,
  });
  final AppState app;
  final School school;

  /// Opened on the way to the students because the school has no location
  /// yet: offers LATER, and goes on to the students after saving.
  final bool firstVisit;

  @override
  State<SchoolDetailsScreen> createState() => _SchoolDetailsScreenState();
}

class _SchoolDetailsScreenState extends State<SchoolDetailsScreen> {
  GeoFix? _fix; // taken on this visit, not yet saved
  bool _finding = false, _saving = false;
  String _error = '';
  String? _region, _sub, _district;

  AppState get app => widget.app;
  School get school => widget.school;

  @override
  void initState() {
    super.initState();
    if (school.district.isNotEmpty) {
      _region = school.region.isEmpty ? null : school.region;
      _sub = school.subRegion.isEmpty ? null : school.subRegion;
      _district = school.district;
    } else {
      // Older schools only have a typed location; use it when it names a district.
      final found = findDistrict(school.location);
      if (found != null) {
        _region = found.region;
        _sub = found.subRegion;
        _district = found.district;
      }
    }
    if (_region != null && !ugPlaces.containsKey(_region)) {
      _region = _sub = _district = null;
    }
  }

  Future<void> _locate() async {
    setState(() {
      _finding = true;
      _error = '';
    });
    try {
      final fix = await app.services.location.current();
      if (mounted) setState(() => _fix = fix);
    } on AppError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not get the location. ($e)');
    } finally {
      if (mounted) setState(() => _finding = false);
    }
  }

  bool get _complete => _region != null && _sub != null && _district != null;

  Future<void> _save() async {
    if (!_complete || _saving) return;
    setState(() {
      _saving = true;
      _error = '';
    });
    try {
      await app.services.data.saveSchoolPlace(
        schoolID: school.id,
        region: _region!,
        subRegion: _sub!,
        district: _district!,
        gps: _fix,
        by: app.session?.agentID ?? '',
      );
      if (!mounted) return;
      final saved = school.copyWith(
        region: _region,
        subRegion: _sub,
        district: _district,
        gps: _fix,
      );
      showToast(context, 'School saved');
      if (widget.firstVisit) {
        _goToStudents(saved);
      } else {
        Navigator.of(context).pop(saved);
      }
    } on AppError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _goToStudents(School s) => Navigator.of(context).pushReplacement(
    MaterialPageRoute<void>(
      builder: (_) => StudentsScreen(app: app, school: s),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            PosTopBar(
              children: [
                PosButton.text(
                  widget.firstVisit ? '‹ Schools' : '‹ Back',
                  onTap: () => Navigator.of(context).maybePop(),
                  height: 40,
                ),
                Expanded(
                  child: Text(
                    school.name,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: C.text,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                widget.firstVisit
                    ? PosButton.text(
                        'Later',
                        onTap: () => _goToStudents(school),
                        height: 40,
                      )
                    : const SizedBox(width: 64),
              ],
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 640),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _heading('LOCATION'),
                        PosCard(child: _locationRow()),
                        if (_error.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 4, bottom: 4),
                            child: Text(
                              _error,
                              style: TextStyle(color: C.red, fontSize: 13),
                            ),
                          ),
                        const SizedBox(height: 12),
                        _heading('AREA'),
                        PosCard(child: _areaFields()),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Container(
              color: C.surface,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 640),
                  child: PosButton.filled(
                    _saving ? 'Saving…' : 'Save',
                    onTap: _complete && !_saving && !_finding ? _save : null,
                    color: C.green,
                    height: 60,
                    width: double.infinity,
                    bold: true,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.only(left: 4, bottom: 6),
    child: Text(
      text,
      style: TextStyle(
        color: C.text2,
        fontSize: 12,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.8,
      ),
    ),
  );

  Widget _locationRow() {
    final fix = _fix ?? school.gps;
    final String main, sub;
    Color subColor = C.text2;
    if (fix == null) {
      main = 'Not set';
      sub = '';
    } else {
      main = '${fix.lat.toStringAsFixed(6)}, ${fix.lng.toStringAsFixed(6)}';
      final acc = fix.accuracy > 0 ? '±${fix.accuracy.round()} m' : '';
      final when = _fix != null
          ? 'not saved yet'
          : fix.setAt > 0
          ? 'saved ${DateFormat('d MMM yyyy').format(DateTime.fromMillisecondsSinceEpoch(fix.setAt))}'
          : 'saved';
      sub = [
        acc,
        if (fix.accuracy > 50) 'weak signal',
        when,
      ].where((s) => s.isNotEmpty).join(' · ');
      if (_fix != null) subColor = fix.accuracy > 50 ? C.amber : C.green;
    }
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                main,
                style: TextStyle(
                  color: fix == null ? C.amber : C.text,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (sub.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(sub, style: TextStyle(color: subColor, fontSize: 13)),
              ],
            ],
          ),
        ),
        const SizedBox(width: 12),
        _finding
            ? const SizedBox(
                width: 260,
                height: 56,
                child: Center(child: CircularProgressIndicator()),
              )
            : PosButton.filled(
                'Use current location',
                onTap: _saving ? null : _locate,
                height: 56,
                bold: true,
              ),
      ],
    );
  }

  Widget _areaFields() {
    final subs = _region == null
        ? const <String>[]
        : ugPlaces[_region]!.keys.toList();
    final districts = (_region == null || _sub == null)
        ? const <String>[]
        : (ugPlaces[_region]![_sub] ?? const <String>[]);
    return Column(
      children: [
        _pick(
          key: const ValueKey('region'),
          label: 'Region',
          options: ugPlaces.keys.toList(),
          value: _region,
          onChanged: (v) => setState(() {
            _region = v;
            _sub = null;
            _district = null;
          }),
        ),
        const SizedBox(height: 12),
        _pick(
          key: ValueKey('sub-$_region'),
          label: 'Sub-region',
          options: subs,
          value: subs.contains(_sub) ? _sub : null,
          onChanged: (v) => setState(() {
            _sub = v;
            _district = null;
          }),
        ),
        const SizedBox(height: 12),
        _pick(
          key: ValueKey('district-$_region-$_sub'),
          label: 'District',
          options: districts,
          value: districts.contains(_district) ? _district : null,
          onChanged: (v) => setState(() => _district = v),
        ),
      ],
    );
  }

  Widget _pick({
    required Key key,
    required String label,
    required List<String> options,
    required String? value,
    required ValueChanged<String?> onChanged,
  }) {
    return DropdownButtonFormField<String>(
      key: key,
      initialValue: value,
      isExpanded: true,
      dropdownColor: C.surfaceVariant,
      style: TextStyle(color: C.text, fontSize: 16),
      decoration: InputDecoration(labelText: label),
      items: [
        for (final o in options) DropdownMenuItem(value: o, child: Text(o)),
      ],
      onChanged: options.isEmpty || _saving ? null : onChanged,
    );
  }
}
