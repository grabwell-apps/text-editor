// The app's regular-expression layer: Boost.Regex (Perl syntax, Boost format strings) run over UTF-8 bytes.
// All positions are byte offsets into the buffer. Functions returning int give 1 = found, 0 = none, -1 = error
// (message via rk_error).
#ifndef REGEXKIT_H
#define REGEXKIT_H
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef struct rk_regex rk_regex;

enum { RK_ICASE = 1, RK_DOTALL = 2 };

/// Compiles a UTF-8 pattern. On failure returns NULL and writes the engine's message to `err`.
rk_regex *rk_compile(const char *pattern, size_t length, int flags, char *err, size_t errlen);
void rk_free(rk_regex *re);
const char *rk_error(const rk_regex *re);

/// First match starting at or after `from` and ending at or before `limit`. With `not_empty_at_from`, an empty
/// match exactly at `from` is skipped.
int rk_find(rk_regex *re, const char *buf, size_t len, size_t from, size_t limit, int not_empty_at_from,
            size_t *mstart, size_t *mend);

/// Last match that starts at or after `lo` and ends at or before `before`.
int rk_find_last(rk_regex *re, const char *buf, size_t len, size_t lo, size_t before, size_t *mstart, size_t *mend);

/// Called for each match; `rep` is the formatted replacement (NULL when no format was given). Return 0 to stop.
typedef int (*rk_match_fn)(void *ctx, size_t mstart, size_t mend, const char *rep, size_t replen);

/// Every non-overlapping match in [lo, hi). Returns the number of matches, or -1 on error.
/// `fmt` (may be NULL) is a Boost-extended format string, or literal text when `literal` is set.
long rk_each(rk_regex *re, const char *buf, size_t len, size_t lo, size_t hi, const char *fmt, size_t fmtlen, int literal,
             void *ctx, rk_match_fn fn);

/// Whether a match starts exactly at `at`; gives its end and, when `fmt` is set, the formatted replacement
/// (free it with rk_free_string).
int rk_match_at(rk_regex *re, const char *buf, size_t len, size_t at, size_t *mend, const char *fmt, size_t fmtlen,
                int literal, char **out, size_t *outlen);

void rk_free_string(char *s);

/// Whether the last search that used this regex found an empty match.
int rk_matched_empty(const rk_regex *re);

#ifdef __cplusplus
}
#endif
#endif
