part of 'book.dart';

enum CategoryRemovalBlock {
  unavailable,
  lastVisible,
  preset,
  children,
  budget,
  merchant,
  draft,
  template,
  plan,
  history,
}

extension CategoryRemoval on LedgerBook {
  // The initial income set also has an extra slot in imported/sample books.
  // Common subcategories are seeded separately when opening the editor.
  static final _presetIds = {
    for (final category in starterCategories()) category.id,
    'otherIncome',
    'redpacket',
  };

  CategoryRemovalBlock? categoryRemovalBlock(Category target) {
    final id = target.id;
    if (!identical(category(id), target)) {
      return CategoryRemovalBlock.unavailable;
    }
    if (target.parent.isEmpty &&
        !categories.any(
          (c) =>
              c != target &&
              c.income == target.income &&
              c.parent.isEmpty &&
              !c.hidden,
        )) {
      return CategoryRemovalBlock.lastVisible;
    }
    if (_presetIds.contains(id) || id.startsWith('quick_')) {
      return CategoryRemovalBlock.preset;
    }
    if (categories.any((c) => c.parent == id)) {
      return CategoryRemovalBlock.children;
    }
    if (caps.containsKey(id)) return CategoryRemovalBlock.budget;
    if (shops.customized(id) ||
        merchants.containsValue(id) ||
        merchantRules.containsValue(id)) {
      return CategoryRemovalBlock.merchant;
    }
    if (draft?['category'] == id) return CategoryRemovalBlock.draft;
    // A linked refund needs its former income category when unlinked.
    bool uses(Entry e) =>
        categoryKey(e) == id || e.incomeLabels?.category == id;
    if (templates.any((t) => uses(t.entry))) {
      return CategoryRemovalBlock.template;
    }
    if (plans.values.any(uses)) return CategoryRemovalBlock.plan;
    if (records.values.any(uses)) return CategoryRemovalBlock.history;
    return null;
  }

  // Recheck at the point of mutation. A new reference may have been saved
  // while the user was reading the confirmation sheet.
  CategoryRemovalBlock? removeUnusedCategory(Category target) {
    final block = categoryRemovalBlock(target);
    if (block != null) return block;
    categories.remove(target);
    for (final key in ['recentExpenseCat', 'recentIncomeCat']) {
      if (options[key] == target.id) options.remove(key);
    }
    touch();
    return null;
  }
}
