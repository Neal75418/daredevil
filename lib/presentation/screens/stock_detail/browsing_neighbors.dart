/// 詳情頁「上一檔/下一檔」導航所需的鄰居資訊
typedef BrowsingNeighbors = ({
  String? prev,
  String? next,
  int position, // 1-based
  int total,
});

/// 由來源清單的有序 [symbols] 推導 [current] 的鄰居
///
/// 回 null 代表不顯示導航列：不是從清單進來（[symbols] 為空）、[current]
/// 不在清單中、或清單只有單檔（無可導航對象）。
BrowsingNeighbors? browsingNeighbors(List<String> symbols, String current) {
  if (symbols.length < 2) return null;
  final i = symbols.indexOf(current);
  if (i < 0) return null;
  return (
    prev: i > 0 ? symbols[i - 1] : null,
    next: i < symbols.length - 1 ? symbols[i + 1] : null,
    position: i + 1,
    total: symbols.length,
  );
}
