import 'package:exercise_player_3d/exercise_player_3d.dart';
// Keep example compatible with both Flutter 3.27+ and 3.50+.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

// Relative import keeps example importable from both example/ and root test/.
// ignore: always_use_package_imports
import 'exercise_filter.dart';
// Relative import keeps example importable from both example/ and root test/.
// ignore: always_use_package_imports
import 'exercise_thumbnail.dart';

/// Searchable, filterable browser for selecting an [Exercise] from a catalog.
class ExerciseBrowser extends StatefulWidget {
  /// Creates an exercise catalog browser.
  const ExerciseBrowser({
    required this.catalog,
    required this.filter,
    required this.onFilterChanged,
    required this.selectedExercise,
    required this.onSelectExercise,
    required this.thumbnailCache,
    required this.sex,
    required this.theme,
    super.key,
  });

  /// Full active exercise catalog.
  final List<Exercise> catalog;

  /// Current search and filter criteria.
  final ExerciseFilter filter;

  /// Called when the user changes any filter criterion or clears filters.
  final ValueChanged<ExerciseFilter> onFilterChanged;

  /// Currently playing exercise, highlighted in the list when present.
  final Exercise? selectedExercise;

  /// Called when the user taps an exercise row.
  final ValueChanged<Exercise> onSelectExercise;

  /// Shared cache for lazy 3D exercise thumbnail previews.
  final ExerciseThumbnailCache thumbnailCache;

  /// Active body model sex for thumbnail previews.
  final ExerciseSex sex;

  /// Active visual theme for thumbnail previews.
  final ExerciseTheme theme;

  @override
  State<ExerciseBrowser> createState() => _ExerciseBrowserState();
}

class _ExerciseBrowserState extends State<ExerciseBrowser> {
  late final TextEditingController _searchController;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController(text: widget.filter.query);
  }

  @override
  void didUpdateWidget(covariant ExerciseBrowser oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.filter.query != _searchController.text) {
      _searchController.value = TextEditingValue(
        text: widget.filter.query,
        selection: TextSelection.collapsed(offset: widget.filter.query.length),
      );
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final filter = widget.filter;
    final muscles = ExerciseFilter.availableMuscles(widget.catalog);
    final categories = ExerciseFilter.availableCategories(widget.catalog);
    final filtered = filter.apply(widget.catalog);
    final selectedMuscle =
        muscles.contains(filter.muscle) ? filter.muscle : null;
    final selectedCategory =
        categories.contains(filter.category) ? filter.category : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _searchController,
                decoration: InputDecoration(
                  isDense: true,
                  border: const OutlineInputBorder(),
                  labelText: 'Search exercises',
                  hintText: 'Name, ID, or muscle',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: filter.query.isNotEmpty
                      ? IconButton(
                          tooltip: 'Clear search',
                          icon: const Icon(Icons.clear),
                          onPressed: () => widget.onFilterChanged(
                            filter.copyWith(query: ''),
                          ),
                        )
                      : null,
                ),
                onChanged: (value) => widget.onFilterChanged(
                  filter.copyWith(query: value),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Semantics(
                      label: 'Filter by muscle',
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String?>(
                          isExpanded: true,
                          isDense: true,
                          value: selectedMuscle,
                          items: [
                            const DropdownMenuItem<String?>(
                              child: Text(
                                'All muscles',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            for (final muscle in muscles)
                              DropdownMenuItem<String?>(
                                value: muscle,
                                child: Text(
                                  muscle,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: (value) => widget.onFilterChanged(
                            filter.copyWith(muscle: value),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Semantics(
                      label: 'Filter by category',
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String?>(
                          isExpanded: true,
                          isDense: true,
                          value: selectedCategory,
                          items: [
                            const DropdownMenuItem<String?>(
                              child: Text(
                                'All categories',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            for (final category in categories)
                              DropdownMenuItem<String?>(
                                value: category,
                                child: Text(
                                  formatExerciseCategory(category),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: categories.isEmpty
                              ? null
                              : (value) => widget.onFilterChanged(
                                    filter.copyWith(category: value),
                                  ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (selectedMuscle != null)
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('Primary only'),
                  value: filter.primaryMuscleOnly,
                  onChanged: (value) => widget.onFilterChanged(
                    filter.copyWith(primaryMuscleOnly: value ?? false),
                  ),
                ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        'Showing ${filtered.length} of ${widget.catalog.length}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ),
                  if (filter.hasActiveFilters)
                    TextButton(
                      onPressed: () => widget.onFilterChanged(filter.clear()),
                      child: const Text('Clear'),
                    ),
                ],
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'No exercises match your filters',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 12),
                        FilledButton.tonal(
                          onPressed: () =>
                              widget.onFilterChanged(filter.clear()),
                          child: const Text('Clear filters'),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  itemCount: filtered.length,
                  itemBuilder: (context, index) {
                    final exercise = filtered[index];
                    final isSelected =
                        widget.selectedExercise?.id == exercise.id;
                    return _ExerciseTile(
                      exercise: exercise,
                      selected: isSelected,
                      thumbnailCache: widget.thumbnailCache,
                      sex: widget.sex,
                      theme: widget.theme,
                      onTap: () => widget.onSelectExercise(exercise),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _ExerciseTile extends StatelessWidget {
  const _ExerciseTile({
    required this.exercise,
    required this.selected,
    required this.thumbnailCache,
    required this.sex,
    required this.theme,
    required this.onTap,
  });

  final Exercise exercise;
  final bool selected;
  final ExerciseThumbnailCache thumbnailCache;
  final ExerciseSex sex;
  final ExerciseTheme theme;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final primaryMuscles = exercise.muscles
        .where((m) => m.share >= 1.0)
        .map((m) => m.name)
        .toList();
    final muscleLabel = primaryMuscles.isNotEmpty
        ? primaryMuscles.join(', ')
        : (exercise.muscles.isNotEmpty ? exercise.muscles.first.name : '');
    final setKey = exercise.set;
    final categoryLabel = setKey != null && setKey.isNotEmpty
        ? formatExerciseCategory(setKey)
        : '';
    final subtitleParts = [
      if (muscleLabel.isNotEmpty) muscleLabel,
      if (categoryLabel.isNotEmpty) categoryLabel,
    ];

    return ListTile(
      dense: true,
      selected: selected,
      leading: ExerciseThumbnailPreview(
        cache: thumbnailCache,
        exercise: exercise,
        sex: sex,
        theme: theme,
        size: 48,
      ),
      title: Text(
        exercise.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: subtitleParts.isNotEmpty
          ? Text(
              subtitleParts.join(' • '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            )
          : null,
      trailing: selected ? const Icon(Icons.check, size: 18) : null,
      onTap: onTap,
    );
  }
}
