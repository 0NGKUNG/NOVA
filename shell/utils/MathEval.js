.pragma library

// Safe recursive-descent arithmetic evaluator (zero eval / zero Function constructor).
// Supports: numbers, + - * / % ^ (right-assoc), unary +/-, parentheses,
// constants (pi, PI, e, E), and allowlisted Math functions.

var CONSTANTS = {
    pi: Math.PI,
    PI: Math.PI,
    e: Math.E,
    E: Math.E
};

var FUNCTIONS = {
    abs: function(args) { return args.length === 1 ? Math.abs(args[0]) : NaN; },
    ceil: function(args) { return args.length === 1 ? Math.ceil(args[0]) : NaN; },
    floor: function(args) { return args.length === 1 ? Math.floor(args[0]) : NaN; },
    round: function(args) { return args.length === 1 ? Math.round(args[0]) : NaN; },
    sqrt: function(args) { return args.length === 1 ? Math.sqrt(args[0]) : NaN; },
    pow: function(args) { return args.length === 2 ? Math.pow(args[0], args[1]) : NaN; },
    sin: function(args) { return args.length === 1 ? Math.sin(args[0]) : NaN; },
    cos: function(args) { return args.length === 1 ? Math.cos(args[0]) : NaN; },
    tan: function(args) { return args.length === 1 ? Math.tan(args[0]) : NaN; },
    log: function(args) { return args.length === 1 ? Math.log(args[0]) : NaN; },
    min: function(args) { return args.length >= 1 ? Math.min.apply(Math, args) : NaN; },
    max: function(args) { return args.length >= 1 ? Math.max.apply(Math, args) : NaN; }
};

function evaluate(expr) {
    if (typeof expr !== "string") return NaN;
    var src = expr.trim();
    if (!src || src.length > 256) return NaN;

    var pos = 0;
    var len = src.length;
    var depth = 0;

    function skipWs() {
        while (pos < len && (src[pos] === " " || src[pos] === "\t" || src[pos] === "\n" || src[pos] === "\r")) {
            pos++;
        }
    }

    function parseExpr() {
        var left = parseTerm();
        while (true) {
            skipWs();
            if (pos >= len) break;
            var ch = src[pos];
            if (ch === "+") {
                pos++;
                left = left + parseTerm();
            } else if (ch === "-") {
                pos++;
                left = left - parseTerm();
            } else {
                break;
            }
        }
        return left;
    }

    function parseTerm() {
        var left = parseUnary();
        while (true) {
            skipWs();
            if (pos >= len) break;
            var ch = src[pos];
            if (ch === "*") {
                pos++;
                left = left * parseUnary();
            } else if (ch === "/") {
                pos++;
                left = left / parseUnary();
            } else if (ch === "%") {
                pos++;
                left = left % parseUnary();
            } else {
                break;
            }
        }
        return left;
    }

    function parseUnary() {
        skipWs();
        if (pos >= len) return NaN;
        if (src[pos] === "+") {
            pos++;
            return parseUnary();
        }
        if (src[pos] === "-") {
            pos++;
            return -parseUnary();
        }
        return parsePower();
    }

    function parsePower() {
        var base = parsePrimary();
        skipWs();
        if (pos < len && src[pos] === "^") {
            pos++;
            var exp = parseUnary(); // right-associative
            return Math.pow(base, exp);
        }
        return base;
    }

    function parsePrimary() {
        skipWs();
        if (pos >= len) return NaN;
        var ch = src[pos];

        if (ch === "(") {
            depth++;
            if (depth > 32) return NaN;
            pos++;
            var inner = parseExpr();
            skipWs();
            if (pos >= len || src[pos] !== ")") return NaN;
            pos++;
            depth--;
            return inner;
        }

        if ((ch >= "0" && ch <= "9") || ch === ".") {
            var start = pos;
            var seenDot = false;
            while (pos < len) {
                var c = src[pos];
                if (c >= "0" && c <= "9") {
                    pos++;
                } else if (c === "." && !seenDot) {
                    seenDot = true;
                    pos++;
                } else {
                    break;
                }
            }
            if (pos < len && (src[pos] === "e" || src[pos] === "E")) {
                var expSave = pos;
                pos++;
                if (pos < len && (src[pos] === "+" || src[pos] === "-")) pos++;
                var expDigits = 0;
                while (pos < len && src[pos] >= "0" && src[pos] <= "9") {
                    pos++;
                    expDigits++;
                }
                if (expDigits === 0) pos = expSave;
            }
            var numStr = src.slice(start, pos);
            if (numStr === ".") return NaN;
            return Number(numStr);
        }

        if ((ch >= "a" && ch <= "z") || (ch >= "A" && ch <= "Z")) {
            var idStart = pos;
            while (pos < len) {
                var ic = src[pos];
                if ((ic >= "a" && ic <= "z") || (ic >= "A" && ic <= "Z") || (ic >= "0" && ic <= "9")) {
                    pos++;
                } else {
                    break;
                }
            }
            var ident = src.slice(idStart, pos);
            skipWs();
            if (pos < len && src[pos] === "(") {
                if (!Object.prototype.hasOwnProperty.call(FUNCTIONS, ident)) return NaN;
                depth++;
                if (depth > 32) return NaN;
                pos++;
                var args = [];
                skipWs();
                if (pos < len && src[pos] === ")") {
                    pos++;
                    depth--;
                    return FUNCTIONS[ident](args);
                }
                while (true) {
                    args.push(parseExpr());
                    skipWs();
                    if (pos >= len) return NaN;
                    if (src[pos] === ",") {
                        pos++;
                        if (args.length > 16) return NaN;
                    } else if (src[pos] === ")") {
                        pos++;
                        depth--;
                        break;
                    } else {
                        return NaN;
                    }
                }
                return FUNCTIONS[ident](args);
            }
            if (Object.prototype.hasOwnProperty.call(CONSTANTS, ident)) {
                return CONSTANTS[ident];
            }
            return NaN;
        }

        return NaN;
    }

    var result = parseExpr();
    skipWs();
    if (pos !== len || depth !== 0) return NaN;
    return (typeof result === "number" && isFinite(result)) ? result : NaN;
}
