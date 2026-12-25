import 'package:material_ui/material_ui.dart';

import '../../audio/dual_deck_orchestrator.dart';
import '../../core/models/party_curation.dart';
import '../../data/jukebox_database.dart';
import '../core/jukebox_themes.dart';

/// Host dialog for managing Auto-DJ Party Mood profiles and "Do Not Play" exclusions.
class PartyCurationDialog extends StatefulWidget {
  const PartyCurationDialog({
    super.key,
    required this.orchestrator,
    required this.database,
  });

  final DualDeckOrchestrator orchestrator;
  final JukeboxDatabase database;

  @override
  State<PartyCurationDialog> createState() => _PartyCurationDialogState();
}

class _PartyCurationDialogState extends State<PartyCurationDialog> {
  int _tab = 0; // 0 = Moods, 1 = Do Not Play

  // Mood editor state
  String? _editingMoodId;
  final TextEditingController _moodNameCtrl = TextEditingController();
  final TextEditingController _genreSearchCtrl = TextEditingController();
  final Set<String> _selectedGenres = <String>{};
  final Set<String> _selectedFolders = <String>{};

  // Exclusion quick-add state
  ExclusionRuleType _newRuleType = ExclusionRuleType.genre;
  ExclusionScope _newRuleScope = ExclusionScope.both;
  String? _newRuleValue;

  late List<({String genre, int count})> _allGenres;
  late List<({String directory, int count})> _allFolders;

  @override
  void initState() {
    super.initState();
    _allGenres = widget.database.getGenreCounts();
    _allFolders = widget.database.getDirectoryCounts();
  }

  @override
  void dispose() {
    _moodNameCtrl.dispose();
    _genreSearchCtrl.dispose();
    super.dispose();
  }

  void _startNewMood() {
    setState(() {
      _editingMoodId = '';
      _moodNameCtrl.clear();
      _genreSearchCtrl.clear();
      _selectedGenres.clear();
      _selectedFolders.clear();
    });
  }

  void _editMood(PartyMood mood) {
    setState(() {
      _editingMoodId = mood.id;
      _moodNameCtrl.text = mood.name;
      _genreSearchCtrl.clear();
      _selectedGenres
        ..clear()
        ..addAll(mood.genres);
      _selectedFolders
        ..clear()
        ..addAll(mood.folders);
    });
  }

  void _saveMood() {
    final name = _moodNameCtrl.text.trim();
    if (name.isEmpty) return;
    final mood = PartyMood(
      id: _editingMoodId ?? '',
      name: name,
      genres: _selectedGenres.toList()..sort(),
      folders: _selectedFolders.toList()..sort(),
    );
    widget.orchestrator.savePartyMood(mood);
    setState(() => _editingMoodId = null);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ListenableBuilder(
      listenable: widget.orchestrator,
      builder: (context, _) {
        final snap = widget.orchestrator.snapshot;
        return AlertDialog(
          title: Row(
            children: [
              Icon(Icons.auto_awesome_outlined, color: p.accent),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Party Moods & Do Not Play',
                  style: TextStyle(
                    color: p.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 600,
            height: 500,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SegmentedButton<int>(
                  segments: [
                    ButtonSegment(
                      value: 0,
                      icon: const Icon(Icons.mood_outlined, size: 16),
                      label: Text('Party Moods (${snap.partyMoods.length})'),
                    ),
                    ButtonSegment(
                      value: 1,
                      icon: const Icon(Icons.block, size: 16),
                      label: Text('Do Not Play (${snap.exclusions.length})'),
                    ),
                  ],
                  selected: {_tab},
                  onSelectionChanged: (sel) => setState(() => _tab = sel.first),
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: _tab == 0
                      ? _buildMoodsTab(p, snap.partyMoods, snap.activePartyMoodId)
                      : _buildExclusionsTab(p, snap.exclusions),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text('Done', style: TextStyle(color: p.accent)),
            ),
          ],
        );
      },
    );
  }

  Widget _buildMoodsTab(
    JukeboxPalette p,
    List<PartyMood> moods,
    String? activeId,
  ) {
    if (_editingMoodId != null) {
      final q = _genreSearchCtrl.text.trim().toLowerCase();
      final filteredGenres = q.isEmpty
          ? _allGenres
          : _allGenres
              .where((g) => g.genre.toLowerCase().contains(q))
              .toList();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _moodNameCtrl,
                  decoration: InputDecoration(
                    labelText: 'Mood Name (e.g. Warm-up, Dance, Late Night)',
                    isDense: true,
                    filled: true,
                    fillColor: p.raised,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: () => setState(() => _editingMoodId = null),
                child: const Text('Cancel'),
              ),
              const SizedBox(width: 6),
              FilledButton(
                onPressed: _saveMood,
                child: const Text('Save Mood'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _genreSearchCtrl,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: 'Filter genres...',
              prefixIcon: const Icon(Icons.search, size: 17),
              isDense: true,
              filled: true,
              fillColor: p.raised,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'GENRES (${_selectedGenres.length} selected)',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.w700,
                      color: p.textMuted,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final g in filteredGenres.take(60))
                        FilterChip(
                          label: Text(
                            '${g.genre} (${g.count})',
                            style: const TextStyle(fontSize: 11.5),
                          ),
                          visualDensity: VisualDensity.compact,
                          selected: _selectedGenres.contains(g.genre),
                          onSelected: (on) {
                            setState(() {
                              if (on) {
                                _selectedGenres.add(g.genre);
                              } else {
                                _selectedGenres.remove(g.genre);
                              }
                            });
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'FOLDERS (${_selectedFolders.length} selected)',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.w700,
                      color: p.textMuted,
                    ),
                  ),
                  const SizedBox(height: 6),
                  for (final dir in _allFolders.take(40))
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text(
                        dir.directory,
                        style: TextStyle(fontSize: 12, color: p.textPrimary),
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '${dir.count} tracks',
                        style: TextStyle(fontSize: 11, color: p.textMuted),
                      ),
                      value: _selectedFolders.contains(dir.directory),
                      onChanged: (on) {
                        setState(() {
                          if (on == true) {
                            _selectedFolders.add(dir.directory);
                          } else {
                            _selectedFolders.remove(dir.directory);
                          }
                        });
                      },
                    ),
                ],
              ),
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Group multiple genres or folders into switchable Auto-DJ profiles (also switchable from /host).',
                style: TextStyle(color: p.textSecondary, fontSize: 12.5),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: _startNewMood,
              icon: const Icon(Icons.add, size: 16),
              label: const Text('New Mood'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: moods.isEmpty
              ? Center(
                  child: Text(
                    'No Party Moods yet. Tap "New Mood" to create Warm-up, Dance, or Late Night profiles.',
                    style: TextStyle(color: p.textMuted, fontSize: 13),
                    textAlign: TextAlign.center,
                  ),
                )
              : ListView.separated(
                  itemCount: moods.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, i) {
                    final m = moods[i];
                    final isActive = m.id == activeId;
                    return Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: isActive
                            ? p.accent.withValues(alpha: 0.12)
                            : p.raised,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: isActive ? p.accent : p.border,
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  m.name,
                                  style: TextStyle(
                                    color: p.textPrimary,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 14,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${m.genres.length} genre(s) • ${m.folders.length} folder(s)',
                                  style: TextStyle(
                                    color: p.textSecondary,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          OutlinedButton(
                            onPressed: () => widget.orchestrator
                                .setActivePartyMood(isActive ? null : m.id),
                            child: Text(isActive ? 'Deactivate' : 'Activate'),
                          ),
                          IconButton(
                            tooltip: 'Edit mood',
                            icon: Icon(
                              Icons.edit_outlined,
                              size: 18,
                              color: p.textSecondary,
                            ),
                            onPressed: () => _editMood(m),
                          ),
                          IconButton(
                            tooltip: 'Delete mood',
                            icon: Icon(
                              Icons.delete_outline,
                              size: 18,
                              color: p.danger,
                            ),
                            onPressed: () =>
                                widget.orchestrator.deletePartyMood(m.id),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildExclusionsTab(JukeboxPalette p, List<ExclusionRule> rules) {
    final options = _newRuleType == ExclusionRuleType.genre
        ? _allGenres.map((g) => g.genre).toList()
        : _allFolders.map((f) => f.directory).toList();
    if (_newRuleValue != null && !options.contains(_newRuleValue)) {
      _newRuleValue = null;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: p.raised,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: p.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  DropdownButton<ExclusionRuleType>(
                    value: _newRuleType,
                    dropdownColor: p.surface,
                    items: const [
                      DropdownMenuItem(
                        value: ExclusionRuleType.genre,
                        child: Text('Genre'),
                      ),
                      DropdownMenuItem(
                        value: ExclusionRuleType.folder,
                        child: Text('Folder'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) {
                        setState(() {
                          _newRuleType = v;
                          _newRuleValue = null;
                        });
                      }
                    },
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DropdownButton<String>(
                      value: _newRuleValue,
                      isExpanded: true,
                      hint: Text(
                        _newRuleType == ExclusionRuleType.genre
                            ? 'Pick genre to exclude...'
                            : 'Pick folder to exclude...',
                      ),
                      menuMaxHeight: 300,
                      dropdownColor: p.surface,
                      items: [
                        for (final opt in options.take(120))
                          DropdownMenuItem(
                            value: opt,
                            child: Text(opt, overflow: TextOverflow.ellipsis),
                          ),
                      ],
                      onChanged: (v) => setState(() => _newRuleValue = v),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: DropdownButton<ExclusionScope>(
                      value: _newRuleScope,
                      dropdownColor: p.surface,
                      items: const [
                        DropdownMenuItem(
                          value: ExclusionScope.both,
                          child: Text('Block Auto-DJ + Guests'),
                        ),
                        DropdownMenuItem(
                          value: ExclusionScope.autoDjOnly,
                          child: Text('Block Auto-DJ only'),
                        ),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _newRuleScope = v);
                      },
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: _newRuleValue == null
                        ? null
                        : () {
                            widget.orchestrator.addExclusion(
                              type: _newRuleType,
                              value: _newRuleValue!,
                              scope: _newRuleScope,
                              label: _newRuleValue!,
                            );
                            setState(() => _newRuleValue = null);
                          },
                    icon: const Icon(Icons.block, size: 16),
                    label: const Text('Exclude'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: rules.isEmpty
              ? Center(
                  child: Text(
                    'No active Do Not Play rules.\nTip: You can also exclude individual tracks from right-click metadata.',
                    style: TextStyle(color: p.textMuted, fontSize: 13),
                    textAlign: TextAlign.center,
                  ),
                )
              : ListView.separated(
                  itemCount: rules.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (_, i) {
                    final r = rules[i];
                    return Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: p.raised,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: p.border),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: p.accent.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              r.type.label,
                              style: TextStyle(
                                color: p.accent,
                                fontSize: 10,
                                fontFamily: 'monospace',
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  r.displayLabel,
                                  style: TextStyle(
                                    color: p.textPrimary,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Text(
                                  r.scope.label,
                                  style: TextStyle(
                                    color: p.textMuted,
                                    fontSize: 11,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: 'Remove rule',
                            icon: Icon(
                              Icons.close,
                              size: 17,
                              color: p.textMuted,
                            ),
                            onPressed: () =>
                                widget.orchestrator.removeExclusion(r.id),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
