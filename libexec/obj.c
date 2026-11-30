/* obj.c — stateless batch-add helper for the BS shell object model.
 *
 * An OPTIONAL accelerator: core/object.sh keeps the schema, validation and
 * semantics; this helper only adds int64 pairs handed to it by the shell
 * layer. It holds no state between runs — every invocation is one
 * self-contained batch on stdin, and nothing is printed until the whole
 * batch validates (no partial stdout on a bad record).
 *
 * Protocol (stdin):
 *   OBJ1\n
 *   <count>\n                (0..1000000)
 *   <value> <delta>\n        (count lines, two whitespace-separated tokens)
 *
 * Total input is capped at 16 MiB; any byte after the last declared record
 * (another line, a stray character) rejects the batch. stdout: one decimal
 * result per record, in input order.
 *
 * Usage:
 *   obj add         # run one batch from stdin
 *   obj --version   # prints "obj 1"
 *
 * Exit codes: 0 ok, 2 usage/protocol error, 3 I/O error.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>

#define PROTO_VERSION 1
#define MAX_RECORDS 1000000u
#define LINE_MAX 128
#define INPUT_MAX (16u * 1024u * 1024u) /* 16 MiB total stdin budget */

static size_t g_input_bytes; /* total bytes consumed from stdin so far */

static int parse_i64(const char *s, int64_t *out) {
    const unsigned char *p = (const unsigned char *)s;
    int negative = 0;
    uint64_t value = 0;
    uint64_t limit;
    if (*p == '+' || *p == '-') {
        negative = (*p == '-');
        p++;
    }
    if (*p < '0' || *p > '9') return 2;
    limit = negative ? (uint64_t)INT64_MAX + 1u : (uint64_t)INT64_MAX;
    while (*p) {
        unsigned digit;
        if (*p < '0' || *p > '9') return 2;
        digit = (unsigned)(*p - '0');
        if (value > (limit - digit) / 10u) return 2;
        value = value * 10u + digit;
        p++;
    }
    if (negative) {
        *out = (value == (uint64_t)INT64_MAX + 1u)
             ? INT64_MIN : -(int64_t)value;
    } else {
        *out = (int64_t)value;
    }
    return 0;
}

static int add_i64(int64_t a, int64_t b, int64_t *out) {
    if ((b > 0 && a > INT64_MAX - b) ||
        (b < 0 && a < INT64_MIN - b)) return 2;
    *out = a + b;
    return 0;
}

static int parse_count(const char *s, unsigned *out) {
    unsigned value = 0;
    const unsigned char *p = (const unsigned char *)s;
    if (!*p) return 2;
    while (*p) {
        if (*p < '0' || *p > '9') return 2;
        if (value > (MAX_RECORDS - (unsigned)(*p - '0')) / 10u) return 2;
        value = value * 10u + (unsigned)(*p - '0');
        p++;
    }
    *out = value;
    return 0;
}

/* One protocol line, read byte by byte so EVERY consumed byte counts against
 * the 16 MiB budget and an embedded NUL cannot hide behind strlen. The text
 * protocol rejects any NUL with status 2. Line semantics match the former
 * fgets(LINE_MAX) reader: a complete line holds at most size-2 chars + '\n';
 * a longer line is truncated and rejected; a missing newline is only an error
 * when the line filled the buffer — a short final line at EOF is accepted. */
static int read_line(char *buf, size_t size) {
    size_t len = 0;
    int c;
    while ((c = fgetc(stdin)) != EOF) {
        g_input_bytes++;
        if (g_input_bytes > INPUT_MAX) return 2; /* total input budget exceeded */
        if (c == '\0') return 2; /* text protocol: NUL is never valid */
        if (c == '\n') {
            buf[len] = '\0';
            return 0;
        }
        if (len == size - 2) return 2; /* truncated line */
        buf[len++] = (char)c;
    }
    if (ferror(stdin)) return 3; /* a partial line does not turn an I/O error into EOF */
    if (len == 0) return 2; /* clean EOF with no line at all */
    buf[len] = '\0';
    return 0; /* short final line at clean EOF */
}

int main(int argc, char **argv) {
    char line[LINE_MAX];
    char expect[16];
    char a[LINE_MAX], b[LINE_MAX], extra[LINE_MAX];
    unsigned count = 0, i;
    int64_t *results = NULL;
    int64_t x, y;
    int rc = 0;
    int read_rc;

    if (argc == 2 && strcmp(argv[1], "--version") == 0) {
        if (printf("obj %d\n", PROTO_VERSION) < 0 || fflush(stdout) != 0 || ferror(stdout)) {
            fprintf(stderr, "obj: stdout write error\n");
            return 3;
        }
        return 0;
    }
    if (argc != 2 || strcmp(argv[1], "add") != 0) {
        fprintf(stderr, "Usage: obj add | obj --version\n");
        return 2;
    }

    snprintf(expect, sizeof expect, "OBJ%d", PROTO_VERSION);
    read_rc = read_line(line, sizeof line);
    if (read_rc == 3) {
        fprintf(stderr, "obj: stdin read error\n");
        return 3;
    }
    if (read_rc != 0 || strcmp(line, expect) != 0) {
        fprintf(stderr, "obj: expected header %s\n", expect);
        return 2;
    }
    read_rc = read_line(line, sizeof line);
    if (read_rc == 3) {
        fprintf(stderr, "obj: stdin read error\n");
        return 3;
    }
    if (read_rc != 0 || parse_count(line, &count) != 0) {
        fprintf(stderr, "obj: invalid record count\n");
        return 2;
    }
    if (count > 0) {
        results = malloc((size_t)count * sizeof *results);
        if (!results) {
            fprintf(stderr, "obj: out of memory\n");
            return 3;
        }
    }

    /* Validate the whole batch first; results stay in memory until every
     * record parsed and no addition overflowed. Token width 127 = LINE_MAX-1. */
    for (i = 0; i < count; i++) {
        read_rc = read_line(line, sizeof line);
        if (read_rc == 3) {
            fprintf(stderr, "obj: stdin read error\n");
            free(results);
            return 3;
        }
        if (read_rc != 0 ||
            sscanf(line, "%127s %127s %127s", a, b, extra) != 2 ||
            parse_i64(a, &x) != 0 || parse_i64(b, &y) != 0 ||
            add_i64(x, y, &results[i]) != 0) {
            fprintf(stderr, "obj: invalid record %u\n", i + 1);
            free(results);
            return 2;
        }
    }
    /* The batch must end exactly at the declared count: any trailing byte
     * (another line, a stray character, even whitespace) rejects it whole. */
    if (fgetc(stdin) != EOF) {
        fprintf(stderr, "obj: trailing input after %u records\n", count);
        free(results);
        return 2;
    }
    if (ferror(stdin)) {
        fprintf(stderr, "obj: stdin read error\n");
        free(results);
        return 3;
    }
    for (i = 0; i < count; i++) {
        if (printf("%lld\n", (long long)results[i]) < 0) { rc = 3; break; }
    }
    if (rc == 0 && (ferror(stdout) || fflush(stdout) != 0)) rc = 3;
    if (rc != 0) fprintf(stderr, "obj: stdout write error\n");
    free(results);
    return rc;
}