import 'package:flutter/material.dart';

import '../core/theme/app_colors.dart';
import '../symbols/symbol_catalog.dart';
import 'l10n.dart';

/// Wybór obrazka z biblioteki symboli (te same co w godoMyAAC).
class SymbolPickerScreen extends StatefulWidget {
  const SymbolPickerScreen({super.key});

  @override
  State<SymbolPickerScreen> createState() => _SymbolPickerScreenState();
}

class _SymbolPickerScreenState extends State<SymbolPickerScreen> {
  SymbolCategory? _category;
  String _query = '';

  String _categoryName(BuildContext context, SymbolCategory category) {
    final l10n = context.l10n;
    switch (category) {
      case SymbolCategory.needs:
        return l10n.catNeeds;
      case SymbolCategory.talk:
        return l10n.catTalk;
      case SymbolCategory.emotions:
        return l10n.catEmotions;
      case SymbolCategory.activities:
        return l10n.catActivities;
      case SymbolCategory.body:
        return l10n.catBody;
      case SymbolCategory.people:
        return l10n.catPeople;
      case SymbolCategory.weather:
        return l10n.catWeather;
      case SymbolCategory.things:
        return l10n.catThings;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final lang = context.languageCode;
    final query = _query.trim().toLowerCase();
    final symbols = SymbolCatalog.all.where((s) {
      if (_category != null && s.category != _category) return false;
      if (query.isEmpty) return true;
      return s.pl.toLowerCase().contains(query) || s.en.toLowerCase().contains(query);
    }).toList();

    return Scaffold(
      appBar: AppBar(title: Text(l10n.symbolLibrary)),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: TextField(
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded),
                hintText: l10n.searchSymbols,
              ),
              onChanged: (value) => setState(() => _query = value),
            ),
          ),
          SizedBox(
            height: 48,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: ChoiceChip(
                    label: Text(l10n.catAll),
                    selected: _category == null,
                    onSelected: (_) => setState(() => _category = null),
                  ),
                ),
                for (final category in SymbolCategory.values)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: ChoiceChip(
                      label: Text(_categoryName(context, category)),
                      selected: _category == category,
                      onSelected: (_) => setState(() => _category = category),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: GridView.builder(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 120,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 0.82,
              ),
              itemCount: symbols.length,
              itemBuilder: (context, index) {
                final symbol = symbols[index];
                return Material(
                  color: context.aac.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(color: context.aac.line, width: 1.5),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => Navigator.of(context).pop(symbol),
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Column(
                        children: [
                          Expanded(
                            child: Container(
                              decoration: BoxDecoration(
                                color: AppColors.tileWindow,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              padding: const EdgeInsets.all(4),
                              child: Image.asset(symbol.asset, fit: BoxFit.contain),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            symbol.label(lang),
                            maxLines: 2,
                            textAlign: TextAlign.center,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, height: 1.1),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
