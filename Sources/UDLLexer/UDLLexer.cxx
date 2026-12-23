// The app's user-defined language lexer. Our own code, written from the user-visible rules in the feature map
// (map/4 rows UD15–UD58): keyword groups, prefix mode, multi-word keywords, comments with continue and close
// markers, eight delimiters with escapes, numbers with prefixes/extras/suffixes/ranges, two operator lists,
// three kinds of folding, nesting, and fold-compact.
//
// Styles: 0 default, 1 comment, 2 line comment, 3 number, 4–11 keyword groups 1–8, 12 operators,
// 13 folding in code 1, 14 folding in code 2, 15 folding in comment, 16–23 delimiters 1–8.
//
// Configuration (SCI_SETPROPERTY). Lists are separated by '\n'. In "entry" lists each entry may hold several
// alternatives separated by '\x1f'; the alternative "\x02" stands for any line ending. In "word" lists an item that
// starts with '"' (any whitespace between words) or '\'' (spaces and tabs only) is a multi-word keyword whose words
// are separated by single spaces.
//   udl.ignoreCase, udl.foldCompact, udl.foldComments   "0" / "1"
//   udl.lineCommentPosition   0 anywhere, 1 first column only, 2 after leading whitespace
//   udl.decimal               0 dot, 1 comma, 2 both
//   udl.keywords.N (N = 1–8)  word list; udl.prefix.N "1" = prefix mode
//   udl.operators1            symbol list (found anywhere);  udl.operators2  word list (must stand alone)
//   udl.fold1.open|middle|close   symbol lists;  udl.fold2.*  and  udl.foldComment.*  word lists
//   udl.lineComment.open|continue|close,  udl.comment.open|close     entry lists, aligned by position
//   udl.delimiter.N.open|escape|close (N = 1–8)                      entry lists, aligned by position
//   udl.number.prefix1|prefix2|extras1|extras2|suffix1|suffix2|range symbol lists
//   udl.nesting.S             nesting flags of style S (1, 2, 16–23)

#include <cstring>
#include <string>
#include <string_view>
#include <vector>
#include <map>
#include <unordered_set>
#include <algorithm>

#include "ILexer.h"
#include "Scintilla.h"
#include "UDLLexer.h"

namespace {

enum : int { sDefault = 0, sComment = 1, sLineComment = 2, sNumber = 3, sKeyword1 = 4, sOperator = 12,
             sFold1 = 13, sFold2 = 14, sFoldComment = 15, sDelimiter1 = 16 };
// Nesting flags, in the order of the Styler's check boxes.
constexpr unsigned nestDelimiter1 = 1u << 0, nestComment = 1u << 8, nestLineComment = 1u << 9, nestKeyword1 = 1u << 10,
                   nestOperators1 = 1u << 18, nestOperators2 = 1u << 19, nestNumbers = 1u << 20;

struct Alternative { std::string text; bool eol = false; };
using Entry = std::vector<Alternative>;
struct Word { std::vector<std::string> words; char multi = 0; };

/// A word list split for fast lookup: plain words in a set, the rest (multi-word, prefix mode) scanned.
struct WordGroup {
    std::unordered_set<std::string> exact;
    std::vector<Word> multi;
    std::vector<std::string> prefixes;
    bool prefixMode = false;
    bool empty() const { return exact.empty() && multi.empty() && prefixes.empty(); }
};

enum FrameKind { frameComment = 1, frameLineComment = 2, frameDelimiter = 3 };
struct Frame {
    int kind = 0, index = 0, entry = 0;
    bool operator==(const Frame &o) const { return kind == o.kind && index == o.index && entry == o.entry; }
};
struct LineInfo { std::vector<Frame> stack; int levelNext = SC_FOLDLEVELBASE; bool pureComment = false; };

inline bool isBlank(char c) { return c == ' ' || c == '\t' || c == '\f' || c == '\v'; }
inline bool isEOL(char c) { return c == '\r' || c == '\n'; }
inline bool isDigit(char c) { return c >= '0' && c <= '9'; }
inline char lower(char c) { return (c >= 'A' && c <= 'Z') ? char(c + 32) : c; }
inline int utf8Length(unsigned char c) { return c < 0x80 ? 1 : c >= 0xF0 ? 4 : c >= 0xE0 ? 3 : c >= 0xC0 ? 2 : 1; }

std::vector<std::string> split(const std::string &s, char sep, bool keepEmpty) {
    std::vector<std::string> out;
    size_t start = 0;
    while (start <= s.size()) {
        size_t end = s.find(sep, start);
        if (end == std::string::npos) end = s.size();
        std::string part = s.substr(start, end - start);
        if (keepEmpty || !part.empty()) out.push_back(part);
        start = end + 1;
    }
    return out;
}

class LexerUDL : public Scintilla::ILexer5 {
    std::map<std::string, std::string> config;
    bool dirty = true;

    bool ignoreCase = false, foldCompact = false, foldComments = false;
    int lineCommentPosition = 0, decimal = 0;
    WordGroup keywords[8], operators2, fold2[3], foldComment[3];
    std::vector<std::string> operators1, fold1[3];
    std::vector<Entry> lineOpen, lineContinue, lineClose, commentOpen, commentClose;
    std::vector<Entry> delimOpen[8], delimEscape[8], delimClose[8];
    std::vector<std::string> numPrefix1, numPrefix2, numExtras1, numExtras2, numSuffix1, numSuffix2, numRange;
    unsigned nesting[24] = {};
    std::vector<std::string> forward;   // every symbol found anywhere (ends a word)
    bool forwardFirst[256] = {};
    std::vector<LineInfo> lines;

    // The document being lexed.
    const char *buf = nullptr;
    Sci_Position len = 0;

    std::string get(const std::string &k) const { auto it = config.find(k); return it == config.end() ? std::string() : it->second; }
    bool flag(const std::string &k) const { return get(k) == "1"; }
    int number(const std::string &k) const { std::string v = get(k); return v.empty() ? 0 : atoi(v.c_str()); }

    std::vector<std::string> symbols(const std::string &k) const {
        auto v = split(get(k), '\n', false);
        std::stable_sort(v.begin(), v.end(), [](const std::string &a, const std::string &b) { return a.size() > b.size(); });
        return v;
    }
    std::vector<Entry> entries(const std::string &k) const {
        std::vector<Entry> out;
        std::string raw = get(k);
        if (raw.empty()) return out;
        for (const auto &item : split(raw, '\n', true)) {
            Entry e;
            for (const auto &alt : split(item, '\x1f', false)) {
                if (alt == "\x02") e.push_back({std::string(), true}); else e.push_back({alt, false});
            }
            std::stable_sort(e.begin(), e.end(), [](const Alternative &a, const Alternative &b) { return a.text.size() > b.text.size(); });
            out.push_back(e);
        }
        return out;
    }
    std::string fold(const std::string &s) const {
        if (!ignoreCase) return s;
        std::string o(s); for (auto &c : o) c = lower(c); return o;
    }
    WordGroup words(const std::string &k, bool prefixMode) const {
        WordGroup g; g.prefixMode = prefixMode;
        for (const auto &item : split(get(k), '\n', false)) {
            if ((item[0] == '"' || item[0] == '\'') && item.size() > 1) {
                Word w; w.multi = item[0];
                for (const auto &part : split(item.substr(1), ' ', false)) w.words.push_back(fold(part));
                if (w.words.size() > 1) { g.multi.push_back(w); continue; }
                if (w.words.size() == 1) { (prefixMode ? g.prefixes.push_back(w.words[0]) : (void)g.exact.insert(w.words[0])); }
                continue;
            }
            if (prefixMode) g.prefixes.push_back(fold(item)); else g.exact.insert(fold(item));
        }
        std::stable_sort(g.multi.begin(), g.multi.end(), [](const Word &a, const Word &b) { return a.words.size() > b.words.size(); });
        return g;
    }

    void parse() {
        dirty = false;
        ignoreCase = flag("udl.ignoreCase"); foldCompact = flag("udl.foldCompact"); foldComments = flag("udl.foldComments");
        lineCommentPosition = number("udl.lineCommentPosition"); decimal = number("udl.decimal");
        for (int i = 0; i < 8; i++) {
            std::string n = std::to_string(i + 1);
            keywords[i] = words("udl.keywords." + n, flag("udl.prefix." + n));
            delimOpen[i] = entries("udl.delimiter." + n + ".open");
            delimEscape[i] = entries("udl.delimiter." + n + ".escape");
            delimClose[i] = entries("udl.delimiter." + n + ".close");
        }
        operators1 = symbols("udl.operators1");
        operators2 = words("udl.operators2", false);
        const char *parts[3] = {"open", "middle", "close"};
        for (int i = 0; i < 3; i++) {
            fold1[i] = symbols(std::string("udl.fold1.") + parts[i]);
            fold2[i] = words(std::string("udl.fold2.") + parts[i], false);
            foldComment[i] = words(std::string("udl.foldComment.") + parts[i], false);
        }
        lineOpen = entries("udl.lineComment.open"); lineContinue = entries("udl.lineComment.continue");
        lineClose = entries("udl.lineComment.close");
        commentOpen = entries("udl.comment.open"); commentClose = entries("udl.comment.close");
        numPrefix1 = symbols("udl.number.prefix1"); numPrefix2 = symbols("udl.number.prefix2");
        numExtras1 = symbols("udl.number.extras1"); numExtras2 = symbols("udl.number.extras2");
        numSuffix1 = symbols("udl.number.suffix1"); numSuffix2 = symbols("udl.number.suffix2");
        numRange = symbols("udl.number.range");
        for (int s = 0; s < 24; s++) nesting[s] = unsigned(strtoul(get("udl.nesting." + std::to_string(s)).c_str(), nullptr, 10));

        forward.clear();
        auto addSymbols = [&](const std::vector<std::string> &v) { for (auto &t : v) if (!t.empty()) forward.push_back(t); };
        auto addEntries = [&](const std::vector<Entry> &v) { for (auto &e : v) for (auto &a : e) if (!a.eol && !a.text.empty()) forward.push_back(a.text); };
        addSymbols(operators1); for (auto &f : fold1) addSymbols(f);
        addEntries(lineOpen); addEntries(commentOpen);
        for (auto &d : delimOpen) addEntries(d);
        std::stable_sort(forward.begin(), forward.end(), [](const std::string &a, const std::string &b) { return a.size() > b.size(); });
        std::memset(forwardFirst, 0, sizeof forwardFirst);
        for (auto &t : forward) forwardFirst[static_cast<unsigned char>(t[0])] = true;
        lines.clear();
    }

    // MARK: Matching

    char at(Sci_Position p) const { return p >= 0 && p < len ? buf[p] : '\0'; }
    bool matches(Sci_Position p, const std::string &t, bool ci) const {
        if (t.empty() || p + Sci_Position(t.size()) > len) return false;
        for (size_t i = 0; i < t.size(); i++) {
            char c = buf[p + Sci_Position(i)];
            if (ci ? lower(c) != t[i] : c != t[i]) return false;
        }
        return true;
    }
    /// Length of the longest symbol of `list` at p, or 0.
    Sci_Position symbolAt(Sci_Position p, const std::vector<std::string> &list) const {
        for (auto &t : list) if (matches(p, t, false)) return Sci_Position(t.size());
        return 0;
    }
    Sci_Position eolLength(Sci_Position p) const {
        if (at(p) == '\r') return at(p + 1) == '\n' ? 2 : 1;
        return at(p) == '\n' ? 1 : 0;
    }
    /// Length of an alternative of `e` matching at p (a line-ending alternative matches with length 0 at a line end).
    Sci_Position entryAt(Sci_Position p, const Entry &e, bool &eol) const {
        eol = false;
        for (auto &a : e) {
            if (a.eol) { if (isEOL(at(p)) || p >= len) { eol = true; return 0; } continue; }
            if (matches(p, a.text, false)) return Sci_Position(a.text.size());
        }
        return -1;
    }
    static const Entry *aligned(const std::vector<Entry> &list, int i) {
        if (list.empty()) return nullptr;
        return &list[size_t(std::min<int>(i, int(list.size()) - 1))];
    }
    bool forwardAt(Sci_Position p) const {
        if (!forwardFirst[static_cast<unsigned char>(at(p))]) return false;
        for (auto &t : forward) if (matches(p, t, false)) return true;
        return false;
    }
    /// End of the word starting at p: up to whitespace, a line end, a symbol, or the enclosing range's end marker.
    Sci_Position wordEnd(Sci_Position p, const Frame *top) const {
        Sci_Position j = p;
        if (j < len && !isBlank(at(j)) && !isEOL(at(j))) j += utf8Length(static_cast<unsigned char>(at(j)));
        while (j < len) {
            char c = at(j);
            if (isBlank(c) || isEOL(c) || forwardAt(j) || closesAt(j, top)) break;
            j += utf8Length(static_cast<unsigned char>(c));
        }
        return std::min(j, len);
    }
    bool closesAt(Sci_Position p, const Frame *top) const {
        if (!top) return false;
        bool eol = false;
        const Entry *e = nullptr;
        if (top->kind == frameComment) e = aligned(commentClose, top->index);
        else if (top->kind == frameLineComment) e = aligned(lineClose, top->index);
        else if (top->kind == frameDelimiter) {
            // An escape also ends a word, so that the character it protects is never read as the end marker.
            const Entry *esc = aligned(delimEscape[top->index], top->entry);
            if (esc && entryAt(p, *esc, eol) > 0) return true;
            e = aligned(delimClose[top->index], top->entry);
        }
        return e && entryAt(p, *e, eol) > 0;
    }
    bool wordEquals(Sci_Position p, Sci_Position end, const std::string &w) const {
        return Sci_Position(w.size()) == end - p && matches(p, w, ignoreCase);
    }
    /// End of a word-list match starting at p (the word is [p, we)), or -1.
    Sci_Position groupAt(Sci_Position p, Sci_Position we, const WordGroup &g, const Frame *top) const {
        if (g.empty() || we <= p) return -1;
        for (auto &m : g.multi) {
            if (!wordEquals(p, we, m.words[0])) continue;
            Sci_Position q = we;
            bool ok = true;
            for (size_t i = 1; i < m.words.size() && ok; i++) {
                Sci_Position s = q;
                while (s < len && (isBlank(at(s)) || (m.multi == '"' && isEOL(at(s))))) s++;
                if (s == q) { ok = false; break; }
                Sci_Position e = wordEnd(s, top);
                if (!wordEquals(s, e, m.words[i])) ok = false; else q = e;
            }
            if (ok) return q;
        }
        std::string w(buf + p, size_t(we - p));
        if (ignoreCase) for (auto &c : w) c = lower(c);
        if (g.exact.count(w)) return we;
        for (auto &pre : g.prefixes) if (w.compare(0, pre.size(), pre) == 0) return we;
        return -1;
    }

    /// End of a number starting at p, or -1. Numbers must end at a separator; a range joins two numbers.
    Sci_Position numberAt(Sci_Position p) const {
        auto digits = [&](Sci_Position q) { while (q < len && isDigit(at(q))) q++; return q; };
        auto anyOf = [&](Sci_Position q, const std::vector<std::string> &list) -> Sci_Position {
            for (auto &t : list) if (matches(q, t, ignoreCase)) return Sci_Position(t.size());
            return 0;
        };
        auto isSep = [&](char c) { return c == '.' ? decimal != 1 : c == ',' ? decimal >= 1 : false; };
        auto single = [&](Sci_Position start) -> Sci_Position {
            Sci_Position best = -1;
            for (auto &pre : numPrefix2) if (matches(start, pre, ignoreCase)) {
                Sci_Position q = start + Sci_Position(pre.size()), s = q;
                for (;;) { if (isDigit(at(q))) { q++; continue; } Sci_Position x = anyOf(q, numExtras1); if (x) { q += x; continue; } break; }
                if (q > s) { best = std::max(best, q); }
            }
            for (auto &pre : numPrefix1) if (matches(start, pre, ignoreCase)) {
                Sci_Position s = start + Sci_Position(pre.size()), q = digits(s);
                if (q > s) best = std::max(best, q);
            }
            if (best > 0) return best;
            Sci_Position q = digits(start);
            if (q == start) {
                if (!(isSep(at(start)) && isDigit(at(start + 1)))) return -1;
            }
            if (isSep(at(q)) && isDigit(at(q + 1))) q = digits(q + 1);
            // Suffixes: extras 2 then suffix 1, or suffix 2 right after the digits.
            Sci_Position r = q;
            for (;;) { Sci_Position x = anyOf(r, numExtras2); if (!x) break; r += x; }
            Sci_Position s1 = anyOf(r, numSuffix1);
            if (s1) return r + s1;
            Sci_Position s2 = anyOf(q, numSuffix2);
            return q + s2;
        };
        auto separated = [&](Sci_Position q) {
            return q >= len || isBlank(at(q)) || isEOL(at(q)) || forwardAt(q);
        };
        Sci_Position q = single(p);
        if (q < 0) return -1;
        for (auto &r : numRange) if (matches(q, r, false)) {
            Sci_Position q2 = single(q + Sci_Position(r.size()));
            if (q2 > 0 && separated(q2)) return q2;
        }
        return separated(q) ? q : -1;
    }

    static int frameStyle(const Frame &f) {
        return f.kind == frameComment ? sComment : f.kind == frameLineComment ? sLineComment : sDelimiter1 + f.index;
    }
    /// Line comments allowed here under "Line comment position".
    bool lineCommentAllowed(Sci_Position p, Sci_Position lineStart) const {
        if (lineCommentPosition == 1) return p == lineStart;
        if (lineCommentPosition == 2) { for (Sci_Position q = lineStart; q < p; q++) if (!isBlank(at(q))) return false; }
        return true;
    }
    bool linePureComment(Sci_Position lineStart) const {
        Sci_Position q = lineStart;
        while (q < len && isBlank(at(q))) q++;
        if (lineCommentPosition == 1 && q != lineStart) return false;
        bool eol = false;
        for (auto &e : lineOpen) if (entryAt(q, e, eol) > 0) return true;
        return false;
    }

public:
    // MARK: Lexing

    void SCI_METHOD Lex(Sci_PositionU startPos, Sci_Position lengthDoc, int, Scintilla::IDocument *doc) override {
        if (dirty) parse();
        len = doc->Length();
        buf = doc->BufferPointer();
        Sci_Position endPos = Sci_Position(startPos) + lengthDoc;
        // Back up one line: a change can alter whether the line before starts a fold.
        Sci_Position line = doc->LineFromPosition(Sci_Position(startPos));
        if (line > 0) line--;
        Sci_Position pos = doc->LineStart(line);
        LineInfo prev;
        if (line > 0 && size_t(line - 1) < lines.size()) prev = lines[size_t(line - 1)];
        else if (line > 0) { line = 0; pos = 0; }
        std::vector<Frame> stack = prev.stack;
        bool prevPure = prev.pureComment;
        int levelCurrent = prev.levelNext, levelNext = levelCurrent, levelMin = levelCurrent;
        int visible = 0;
        bool pure = false, continued = false, boundary = true;
        Sci_Position lineStart = pos;

        doc->StartStyling(pos);
        Sci_Position styled = pos;
        auto colour = [&](Sci_Position end, int style) {
            if (end > styled) { doc->SetStyleFor(end - styled, char(style)); styled = end; }
        };
        auto top = [&]() -> const Frame * { return stack.empty() ? nullptr : &stack.back(); };
        auto currentStyle = [&]() { return stack.empty() ? sDefault : frameStyle(stack.back()); };
        auto allowed = [&](unsigned f) { return stack.empty() || (nesting[frameStyle(stack.back())] & f) != 0; };
        auto token = [&](Sci_Position n, int style) { colour(pos, currentStyle()); colour(pos + n, style); pos += n; visible++; };
        auto foldOpen = [&]() { levelNext++; };
        auto foldClose = [&]() { if (levelNext > SC_FOLDLEVELBASE) levelNext--; levelMin = std::min(levelMin, levelNext); };
        auto foldMiddle = [&]() { levelMin = std::min(levelMin, levelNext - 1); };
        auto finishLine = [&]() {
            bool blank = visible == 0;
            if (foldComments && pure && stack.empty()) {
                Sci_Position nextStart = pos;
                bool nextPure = nextStart < len && linePureComment(nextStart);
                if (!prevPure && nextPure) levelNext++;
                else if (prevPure && !nextPure && levelNext > SC_FOLDLEVELBASE) levelNext--;
            }
            int levelUse = (levelMin < levelCurrent && levelNext > levelMin) ? levelMin : levelCurrent;
            int lev = levelUse | (levelNext << 16);
            if (levelUse < levelNext) lev |= SC_FOLDLEVELHEADERFLAG;
            if (blank && foldCompact) lev |= SC_FOLDLEVELWHITEFLAG;
            if (doc->GetLevel(line) != lev) doc->SetLevel(line, lev);
            if (size_t(line) >= lines.size()) lines.resize(size_t(line) + 1);
            lines[size_t(line)] = LineInfo{stack, levelNext, pure && stack.empty()};
            prevPure = pure && stack.empty();
            line++;
            levelCurrent = levelMin = levelNext;
            visible = 0; pure = false; continued = false; boundary = true;
            lineStart = pos;
        };

        while (true) {
            if (pos >= len) { colour(len, currentStyle()); finishLine(); break; }
            if (pos >= endPos && pos == lineStart) break;
            char ch = at(pos);
            const Frame *f = top();

            if (isEOL(ch)) {
                Sci_Position n = eolLength(pos);
                if (f && f->kind == frameDelimiter) {
                    const Entry *close = aligned(delimClose[f->index], f->entry);
                    bool eol = false;
                    if (close && entryAt(pos, *close, eol) == 0 && eol) { colour(pos + n, currentStyle()); stack.pop_back(); pos += n; finishLine(); continue; }
                }
                if (f && f->kind == frameLineComment && !continued) {
                    colour(pos + n, sLineComment); stack.pop_back(); pos += n; finishLine(); continue;
                }
                colour(pos + n, currentStyle());
                pos += n;
                finishLine();
                continue;
            }
            if (isBlank(ch)) { pos++; boundary = true; continue; }

            // Inside a range: its end marker and escape come first.
            if (f) {
                bool eol = false;
                if (f->kind == frameComment) {
                    const Entry *close = aligned(commentClose, f->index);
                    Sci_Position n = close ? entryAt(pos, *close, eol) : -1;
                    if (n > 0) { token(n, sComment); stack.pop_back(); if (foldComments) foldClose(); boundary = true; continue; }
                } else if (f->kind == frameLineComment) {
                    const Entry *close = aligned(lineClose, f->index);
                    Sci_Position n = close ? entryAt(pos, *close, eol) : -1;
                    if (n > 0) { token(n, sLineComment); stack.pop_back(); boundary = true; continue; }
                    const Entry *cont = aligned(lineContinue, f->index);
                    n = cont ? entryAt(pos, *cont, eol) : -1;
                    if (n > 0) {
                        Sci_Position q = pos + n;
                        while (q < len && isBlank(at(q))) q++;
                        if (q >= len || isEOL(at(q))) { continued = true; token(n, sLineComment); continue; }
                    }
                } else {
                    const Entry *esc = aligned(delimEscape[f->index], f->entry);
                    Sci_Position n = esc ? entryAt(pos, *esc, eol) : -1;
                    if (n > 0 && pos + n < len && !isEOL(at(pos + n))) {
                        pos += n + utf8Length(static_cast<unsigned char>(at(pos + n))); visible++; continue;
                    }
                    const Entry *close = aligned(delimClose[f->index], f->entry);
                    n = close ? entryAt(pos, *close, eol) : -1;
                    if (n > 0) { token(n, currentStyle()); stack.pop_back(); boundary = true; continue; }
                }
            }

            // Openers: line comment, comment, delimiters 1–8.
            bool opened = false;
            if (allowed(nestLineComment) && lineCommentAllowed(pos, lineStart)) {
                bool eol = false;
                for (size_t i = 0; i < lineOpen.size() && !opened; i++) {
                    Sci_Position n = entryAt(pos, lineOpen[i], eol);
                    if (n > 0) {
                        if (visible == 0 && stack.empty()) pure = true;
                        colour(pos, currentStyle()); stack.push_back({frameLineComment, int(i), 0});
                        token(n, sLineComment); opened = true;
                    }
                }
            }
            if (!opened && allowed(nestComment)) {
                bool eol = false;
                for (size_t i = 0; i < commentOpen.size() && !opened; i++) {
                    Sci_Position n = entryAt(pos, commentOpen[i], eol);
                    if (n > 0) {
                        colour(pos, currentStyle()); stack.push_back({frameComment, int(i), 0});
                        token(n, sComment); if (foldComments) foldOpen(); opened = true;
                    }
                }
            }
            for (int d = 0; d < 8 && !opened; d++) {
                if (!allowed(nestDelimiter1 << d)) continue;
                bool eol = false;
                for (size_t e = 0; e < delimOpen[d].size() && !opened; e++) {
                    Sci_Position n = entryAt(pos, delimOpen[d][e], eol);
                    if (n > 0) {
                        colour(pos, currentStyle()); stack.push_back({frameDelimiter, d, int(e)});
                        token(n, sDelimiter1 + d); opened = true;
                    }
                }
            }
            if (opened) { boundary = true; continue; }

            // Numbers at the start of a word.
            if (boundary && allowed(nestNumbers)) {
                Sci_Position q = numberAt(pos);
                if (q > pos) { token(q - pos, sNumber); boundary = false; continue; }
            }
            // Folding in code 1 and Operators 1: symbols found anywhere.
            if (stack.empty()) {
                bool done = false;
                for (int k = 0; k < 3 && !done; k++) {
                    Sci_Position n = symbolAt(pos, fold1[k]);
                    if (n > 0) { token(n, sFold1); k == 0 ? foldOpen() : k == 1 ? foldMiddle() : foldClose(); done = true; }
                }
                if (done) { boundary = true; continue; }
            }
            if (allowed(nestOperators1)) {
                Sci_Position n = symbolAt(pos, operators1);
                if (n > 0) { token(n, sOperator); boundary = true; continue; }
            }
            // Words: folding in code 2 / in comment, Operators 2, keyword groups.
            if (boundary) {
                Sci_Position we = wordEnd(pos, f);
                Sci_Position e = -1;
                if (stack.empty()) {
                    for (int k = 0; k < 3 && e < 0; k++) {
                        e = groupAt(pos, we, fold2[k], f);
                        if (e > 0) { token(e - pos, sFold2); k == 0 ? foldOpen() : k == 1 ? foldMiddle() : foldClose(); }
                    }
                } else if (f->kind == frameComment || f->kind == frameLineComment) {
                    for (int k = 0; k < 3 && e < 0; k++) {
                        e = groupAt(pos, we, foldComment[k], f);
                        if (e > 0) { token(e - pos, sFoldComment); k == 0 ? foldOpen() : k == 1 ? foldMiddle() : foldClose(); }
                    }
                }
                if (e < 0 && allowed(nestOperators2)) {
                    e = groupAt(pos, we, operators2, f);
                    if (e > 0) token(e - pos, sOperator);
                }
                for (int g = 0; g < 8 && e < 0; g++) {
                    if (!allowed(nestKeyword1 << g)) continue;
                    e = groupAt(pos, we, keywords[g], f);
                    if (e > 0) token(e - pos, sKeyword1 + g);
                }
                if (e > 0) { boundary = false; continue; }
                // A plain word keeps the surrounding style.
                visible++;
                pos = we;
                boundary = false;
                continue;
            }
            visible++;
            pos += utf8Length(static_cast<unsigned char>(ch));
            boundary = false;
        }
        colour(pos, currentStyle());
        buf = nullptr;
    }

    void SCI_METHOD Fold(Sci_PositionU, Sci_Position, int, Scintilla::IDocument *) override {}   // levels are set by Lex

    // MARK: ILexer5 housekeeping

    int SCI_METHOD Version() const override { return Scintilla::lvRelease5; }
    void SCI_METHOD Release() override { delete this; }
    const char *SCI_METHOD PropertyNames() override { return ""; }
    int SCI_METHOD PropertyType(const char *) override { return SC_TYPE_STRING; }
    const char *SCI_METHOD DescribeProperty(const char *) override { return ""; }
    Sci_Position SCI_METHOD PropertySet(const char *key, const char *val) override {
        std::string k(key), v(val ? val : "");
        auto it = config.find(k);
        if (it != config.end() && it->second == v) return -1;
        config[k] = v;
        dirty = true;
        return 0;
    }
    const char *SCI_METHOD PropertyGet(const char *key) override {
        auto it = config.find(key);
        return it == config.end() ? "" : it->second.c_str();
    }
    const char *SCI_METHOD DescribeWordListSets() override { return ""; }
    Sci_Position SCI_METHOD WordListSet(int, const char *) override { return -1; }
    void *SCI_METHOD PrivateCall(int, void *) override { return nullptr; }
    int SCI_METHOD LineEndTypesSupported() override { return SC_LINE_END_TYPE_DEFAULT; }
    int SCI_METHOD AllocateSubStyles(int, int) override { return -1; }
    int SCI_METHOD SubStylesStart(int) override { return -1; }
    int SCI_METHOD SubStylesLength(int) override { return 0; }
    int SCI_METHOD StyleFromSubStyle(int subStyle) override { return subStyle; }
    int SCI_METHOD PrimaryStyleFromStyle(int style) override { return style; }
    void SCI_METHOD FreeSubStyles() override {}
    void SCI_METHOD SetIdentifiers(int, const char *) override {}
    int SCI_METHOD DistanceToSecondaryStyles() override { return 0; }
    const char *SCI_METHOD GetSubStyleBases() override { return ""; }
    int SCI_METHOD NamedStyles() override { return 24; }
    const char *SCI_METHOD NameOfStyle(int style) override {
        static const char *names[24] = {"DEFAULT", "COMMENTS", "LINE COMMENTS", "NUMBERS", "KEYWORDS1", "KEYWORDS2",
            "KEYWORDS3", "KEYWORDS4", "KEYWORDS5", "KEYWORDS6", "KEYWORDS7", "KEYWORDS8", "OPERATORS", "FOLDER IN CODE1",
            "FOLDER IN CODE2", "FOLDER IN COMMENT", "DELIMITERS1", "DELIMITERS2", "DELIMITERS3", "DELIMITERS4",
            "DELIMITERS5", "DELIMITERS6", "DELIMITERS7", "DELIMITERS8"};
        return style >= 0 && style < 24 ? names[style] : "";
    }
    const char *SCI_METHOD TagsOfStyle(int) override { return ""; }
    const char *SCI_METHOD DescriptionOfStyle(int) override { return ""; }
    const char *SCI_METHOD GetName() override { return "udl"; }
    int SCI_METHOD GetIdentifier() override { return 0; }
};

}

extern "C" void *NWCreateUDLLexer(void) {
    return static_cast<Scintilla::ILexer5 *>(new LexerUDL());
}
