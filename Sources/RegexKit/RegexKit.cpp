// Our own adapter between UTF-8 buffers and Boost.Regex (Boost Software License, Vendor/boost-regex).
#define BOOST_REGEX_STANDALONE
#define BOOST_HAS_THREADS   // the traits cache is shared by the main thread and background parsers
#include <boost/regex.hpp>
#include <cstring>
#include <iterator>
#include <locale>
#include <string>
#include "RegexKit.h"

namespace {

// Decodes one UTF-8 sequence. Invalid bytes stand for themselves (one byte, value 0x80–0xFF).
int decode(const unsigned char *p, const unsigned char *e, char32_t *cp) {
    unsigned c = p[0];
    if (c < 0x80) { *cp = c; return 1; }
    int n; char32_t v;
    if (c >= 0xC2 && c <= 0xDF) { n = 2; v = c & 0x1F; }
    else if (c >= 0xE0 && c <= 0xEF) { n = 3; v = c & 0x0F; }
    else if (c >= 0xF0 && c <= 0xF4) { n = 4; v = c & 0x07; }
    else { *cp = c; return 1; }
    if (e - p < n) { *cp = c; return 1; }
    for (int i = 1; i < n; i++) {
        unsigned d = p[i];
        if ((d & 0xC0) != 0x80) { *cp = c; return 1; }
        v = (v << 6) | (d & 0x3F);
    }
    if ((n == 3 && v < 0x800) || (n == 4 && (v < 0x10000 || v > 0x10FFFF)) || (v >= 0xD800 && v <= 0xDFFF)) { *cp = c; return 1; }
    *cp = v;
    return n;
}

// Bidirectional iterator over UTF-8 bytes yielding code points (wchar_t is 32-bit on macOS).
class U8It {
public:
    using iterator_category = std::bidirectional_iterator_tag;
    using value_type = wchar_t;
    using difference_type = std::ptrdiff_t;
    using pointer = const wchar_t *;
    using reference = wchar_t;

    U8It() = default;
    U8It(const unsigned char *b, const unsigned char *e, const unsigned char *p) : b_(b), e_(e), p_(p) {}

    wchar_t operator*() const { char32_t c; decode(p_, e_, &c); return static_cast<wchar_t>(c); }
    U8It &operator++() { char32_t c; p_ += decode(p_, e_, &c); return *this; }
    U8It operator++(int) { U8It t = *this; ++*this; return t; }
    U8It &operator--() {
        for (int back = 4; back >= 1; back--) {
            if (p_ - b_ < back) continue;
            char32_t c;
            if (decode(p_ - back, e_, &c) == back) { p_ -= back; return *this; }
        }
        --p_;
        return *this;
    }
    U8It operator--(int) { U8It t = *this; --*this; return t; }
    bool operator==(const U8It &o) const { return p_ == o.p_; }
    bool operator!=(const U8It &o) const { return p_ != o.p_; }
    size_t offset() const { return static_cast<size_t>(p_ - b_); }

private:
    const unsigned char *b_ = nullptr, *e_ = nullptr, *p_ = nullptr;
};

std::wstring widen(const char *s, size_t len) {
    std::wstring out;
    auto p = reinterpret_cast<const unsigned char *>(s), e = p + len;
    while (p < e) { char32_t c; p += decode(p, e, &c); out.push_back(static_cast<wchar_t>(c)); }
    return out;
}

void appendUTF8(std::string &out, char32_t c) {
    if (c < 0x80) out.push_back(char(c));
    else if (c < 0x800) { out.push_back(char(0xC0 | (c >> 6))); out.push_back(char(0x80 | (c & 0x3F))); }
    else if (c < 0x10000) { out.push_back(char(0xE0 | (c >> 12))); out.push_back(char(0x80 | ((c >> 6) & 0x3F))); out.push_back(char(0x80 | (c & 0x3F))); }
    else { out.push_back(char(0xF0 | (c >> 18))); out.push_back(char(0x80 | ((c >> 12) & 0x3F)));
           out.push_back(char(0x80 | ((c >> 6) & 0x3F))); out.push_back(char(0x80 | (c & 0x3F))); }
}

std::string narrow(const std::wstring &w) {
    std::string out;
    out.reserve(w.size());
    for (wchar_t c : w) appendUTF8(out, static_cast<char32_t>(c));
    return out;
}

const std::locale &unicodeLocale() {
    static std::locale loc = [] {
        for (const char *name : {"en_US.UTF-8", "C.UTF-8", "UTF-8"}) {
            try { return std::locale(name); } catch (...) {}
        }
        return std::locale::classic();
    }();
    return loc;
}

} // namespace

struct rk_regex {
    boost::wregex re;
    std::string error;
    bool matchedEmpty = false;
};

using Results = boost::match_results<U8It>;

static boost::regex_constants::match_flag_type baseFlags(size_t from) {
    auto f = boost::regex_constants::match_default;
    if (from > 0) f |= boost::regex_constants::match_prev_avail;
    return f;
}

// Walks matches from `lo` like Perl's /g (after an empty match the next one may not be empty at the same place),
// always letting the engine look back to the buffer start (look-behind, \b, ^).
template <class F>
static void forEachMatch(const boost::wregex &re, const unsigned char *b, size_t len, size_t lo, F f) {
    U8It begin(b, b + len, b), cur(b, b + len, b + lo), last(b, b + len, b + len);
    auto flags = baseFlags(lo);
    Results m;
    while (boost::regex_search(cur, last, m, re, flags, begin)) {
        if (!f(m)) return;
        bool empty = m[0].first == m[0].second;
        cur = m[0].second;
        flags = boost::regex_constants::match_default | boost::regex_constants::match_prev_avail;
        if (empty) {
            if (cur == last) return;
            flags |= boost::regex_constants::match_not_initial_null;
        }
    }
}

extern "C" {

rk_regex *rk_compile(const char *pattern, size_t length, int flags, char *err, size_t errlen) {
    auto *r = new rk_regex();
    try {
        r->re.imbue(unicodeLocale());
        boost::regex_constants::syntax_option_type syntax = boost::regex_constants::perl;
        if (flags & RK_ICASE) syntax = syntax | boost::regex_constants::icase;
        syntax = syntax | ((flags & RK_DOTALL) ? boost::regex_constants::mod_s : boost::regex_constants::no_mod_s);
        r->re.assign(widen(pattern, length), syntax);
        return r;
    } catch (const std::exception &e) {
        if (err && errlen) { std::strncpy(err, e.what(), errlen - 1); err[errlen - 1] = 0; }
        delete r;
        return nullptr;
    }
}

void rk_free(rk_regex *re) { delete re; }
const char *rk_error(const rk_regex *re) { return re ? re->error.c_str() : ""; }
void rk_free_string(char *s) { std::free(s); }
int rk_matched_empty(const rk_regex *re) { return re && re->matchedEmpty; }

int rk_find(rk_regex *re, const char *buf, size_t len, size_t from, size_t limit, int not_empty_at_from,
            size_t *mstart, size_t *mend) {
    auto b = reinterpret_cast<const unsigned char *>(buf);
    U8It begin(b, b + len, b), first(b, b + len, b + from), last(b, b + len, b + len);
    try {
        Results m;
        auto flags = baseFlags(from);
        if (not_empty_at_from) flags |= boost::regex_constants::match_not_initial_null;
        if (!boost::regex_search(first, last, m, re->re, flags, begin)) return 0;
        size_t s = m[0].first.offset(), e = m[0].second.offset();
        if (e > limit) return 0;
        *mstart = s; *mend = e;
        re->matchedEmpty = (s == e);
        return 1;
    } catch (const std::exception &e) {
        re->error = e.what();
        return -1;
    }
}

int rk_find_last(rk_regex *re, const char *buf, size_t len, size_t lo, size_t before, size_t *mstart, size_t *mend) {
    auto b = reinterpret_cast<const unsigned char *>(buf);
    try {
        int found = 0;
        forEachMatch(re->re, b, len, lo, [&](const Results &m) {
            size_t s = m[0].first.offset(), e = m[0].second.offset();
            if (e > before || s >= before) return false;
            *mstart = s; *mend = e; found = 1;
            return true;
        });
        if (found) re->matchedEmpty = (*mstart == *mend);
        return found;
    } catch (const std::exception &e) {
        re->error = e.what();
        return -1;
    }
}

long rk_each(rk_regex *re, const char *buf, size_t len, size_t lo, size_t hi, const char *fmt, size_t fmtlen, int literal,
             void *ctx, rk_match_fn fn) {
    auto b = reinterpret_cast<const unsigned char *>(buf);
    std::wstring wfmt = fmt ? widen(fmt, fmtlen) : std::wstring();
    auto fflags = literal ? boost::regex_constants::format_literal : boost::regex_constants::format_all;
    re->matchedEmpty = false;
    try {
        long n = 0;
        forEachMatch(re->re, b, len, lo, [&](const Results &m) {
            size_t s = m[0].first.offset(), e = m[0].second.offset();
            if (e > hi || s > hi || (s == hi && s != e)) return false;
            if (s == e) re->matchedEmpty = true;
            n++;
            if (fmt) {
                std::wstring out;
                m.format(std::back_inserter(out), wfmt, fflags);
                std::string rep = narrow(out);
                return fn(ctx, s, e, rep.data(), rep.size()) != 0;
            }
            return fn(ctx, s, e, nullptr, 0) != 0;
        });
        return n;
    } catch (const std::exception &e) {
        re->error = e.what();
        return -1;
    }
}

int rk_match_at(rk_regex *re, const char *buf, size_t len, size_t at, size_t *mend, const char *fmt, size_t fmtlen,
                int literal, char **out, size_t *outlen) {
    auto b = reinterpret_cast<const unsigned char *>(buf);
    U8It begin(b, b + len, b), first(b, b + len, b + at), last(b, b + len, b + len);
    try {
        Results m;
        if (!boost::regex_search(first, last, m, re->re, baseFlags(at) | boost::regex_constants::match_continuous, begin)) return 0;
        *mend = m[0].second.offset();
        if (fmt && out) {
            std::wstring w;
            m.format(std::back_inserter(w), widen(fmt, fmtlen),
                     literal ? boost::regex_constants::format_literal : boost::regex_constants::format_all);
            std::string rep = narrow(w);
            *out = static_cast<char *>(std::malloc(rep.size() + 1));
            std::memcpy(*out, rep.data(), rep.size());
            (*out)[rep.size()] = 0;
            *outlen = rep.size();
        }
        return 1;
    } catch (const std::exception &e) {
        re->error = e.what();
        return -1;
    }
}

} // extern "C"
