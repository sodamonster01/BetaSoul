"""
Azeroth Meteorology static checker (real Lua 5.1 compiler + bytecode global audit).

Usage (from the AddOns folder or anywhere):
    python AzerothMeteorology/tools/lint.py [AddonFolder]

Requires:  pip install --user lupa   (bundles a real Lua 5.1 runtime)

Checks, per TOC-listed .lua file:
  1. Compiles with the genuine Lua 5.1 compiler (same language version as WoW).
  2. Dumps bytecode and walks every function prototype for GETGLOBAL/SETGLOBAL:
       - ERROR  any global WRITE not in ALLOWED_GLOBAL_WRITES (leaked local / typo)
       - ERROR  any global READ of an unknown lowercase name (misspelled/unbound local)
       - ERROR  use of Lua libraries that do not exist in WoW (os, io, require, dofile...)
       - INFO   every PascalCase/UPPER global read, with counts, for human review
Exit code 0 = clean, 1 = errors found.
"""
import os
import re
import struct
import sys

try:
    import lupa.lua51 as lua51
except ImportError:
    print("lupa is not installed. Run:  pip install --user lupa")
    sys.exit(2)

# Lua 5.1 + WoW sandbox lowercase globals that are legitimate to read
KNOWN_LOWER_GLOBALS = {
    "_G", "print", "pairs", "ipairs", "next", "type", "tostring", "tonumber", "select",
    "unpack", "pcall", "xpcall", "error", "assert", "rawget", "rawset", "rawequal",
    "setmetatable", "getmetatable", "math", "string", "table", "coroutine", "bit",
    "date", "time", "difftime", "wipe", "tinsert", "tremove", "tContains", "sort",
    "strsplit", "strjoin", "strtrim", "strmatch", "strfind", "strsub", "strlen",
    "strlower", "strupper", "strrep", "strbyte", "strchar", "strrev", "strconcat",
    "format", "gsub", "gmatch", "floor", "ceil", "max", "min", "abs", "sqrt",
    "random", "mod", "issecretvalue", "hooksecurefunc", "securecall", "issecure",
    "geterrorhandler", "seterrorhandler", "debugstack", "debugprofilestop",
    "loadstring", "getfenv", "setfenv", "collectgarbage", "gcinfo", "newproxy",
    "tostringall", "securecallfunction", "canaccessvalue", "canaccesstable",
}
# Standard Lua that does NOT exist inside the WoW client sandbox
FORBIDDEN_GLOBALS = {"os", "io", "require", "dofile", "loadfile", "module", "package", "debug"}
# Globals this addon intentionally creates (TOC SavedVariables are added automatically)
ALLOWED_GLOBAL_WRITE_PATTERNS = [
    r"^SLASH_[A-Z0-9_]+$",
    r"^BINDING_[A-Z0-9_]+$",
    r"^AzerothMeteorology_[A-Za-z0-9_]+$",
]

OP_GETGLOBAL = 5
OP_SETGLOBAL = 7


class Reader:
    def __init__(self, data):
        self.d = data
        self.p = 0
        self.size_t = 8
        self.int_sz = 4

    def byte(self):
        v = self.d[self.p]
        self.p += 1
        return v

    def int(self):
        v = int.from_bytes(self.d[self.p:self.p + self.int_sz], "little", signed=True)
        self.p += self.int_sz
        return v

    def sizet(self):
        v = int.from_bytes(self.d[self.p:self.p + self.size_t], "little", signed=False)
        self.p += self.size_t
        return v

    def string(self):
        n = self.sizet()
        if n == 0:
            return None
        s = self.d[self.p:self.p + n - 1]
        self.p += n
        return s.decode("utf-8", "replace")


def parse_function(r, hits):
    r.string()          # source
    r.int(); r.int()    # linedefined, lastlinedefined
    r.byte(); r.byte(); r.byte(); r.byte()  # nups, numparams, is_vararg, maxstack
    ncode = r.int()
    code = [struct.unpack_from("<I", r.d, r.p + 4 * i)[0] for i in range(ncode)]
    r.p += 4 * ncode
    nk = r.int()
    consts = []
    for _ in range(nk):
        t = r.byte()
        if t == 0:
            consts.append(None)
        elif t == 1:
            consts.append(bool(r.byte()))
        elif t == 3:
            consts.append(struct.unpack_from("<d", r.d, r.p)[0]); r.p += 8
        elif t == 4:
            consts.append(r.string())
        else:
            raise ValueError("unknown constant type %d" % t)
    nproto = r.int()
    for _ in range(nproto):
        parse_function(r, hits)
    nline = r.int()
    lines = [r.int() for _ in range(nline)]
    nloc = r.int()
    for _ in range(nloc):
        r.string(); r.int(); r.int()
    nup = r.int()
    for _ in range(nup):
        r.string()
    for pc, ins in enumerate(code):
        op = ins & 0x3F
        if op in (OP_GETGLOBAL, OP_SETGLOBAL):
            bx = (ins >> 14) & 0x3FFFF
            name = consts[bx] if bx < len(consts) else "?"
            line = lines[pc] if pc < len(lines) else 0
            hits.append(("GET" if op == OP_GETGLOBAL else "SET", name, line))


def dump_globals(lua, src_bytes, chunkname):
    compile_fn = lua.eval(
        "function(src, name) local f, err = loadstring(src, name) "
        "if not f then return false, err end return string.dump(f), false end"
    )
    blob, err = compile_fn(src_bytes, ("@" + chunkname).encode())
    if not blob:
        return None, (err.decode("utf-8", "replace") if isinstance(err, bytes) else str(err))
    r = Reader(blob)
    if blob[:4] != b"\x1bLua" or blob[4] != 0x51:
        return None, "unexpected bytecode header"
    r.int_sz = blob[7]
    r.size_t = blob[8]
    r.p = 12
    hits = []
    parse_function(r, hits)
    return hits, None


def toc_files(addon_dir):
    toc = [f for f in os.listdir(addon_dir) if f.lower().endswith(".toc")]
    if not toc:
        return sorted(f for f in os.listdir(addon_dir) if f.endswith(".lua"))
    out = []
    with open(os.path.join(addon_dir, toc[0]), encoding="utf-8") as fh:
        for line in fh:
            line = line.strip()
            sv = re.match(r"^##\s*SavedVariables(?:PerCharacter)?\s*:\s*(.+)$", line)
            if sv:
                for name in sv.group(1).split(","):
                    name = name.strip()
                    if name:
                        ALLOWED_GLOBAL_WRITE_PATTERNS.append("^" + re.escape(name) + "$")
                continue
            if line and not line.startswith("#") and line.lower().endswith(".lua"):
                out.append(line.replace("\\", "/"))
    return out


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    positional = [a for a in sys.argv[1:] if not a.startswith("-")]
    addon_dir = positional[0] if positional else os.path.dirname(here)
    addon_dir = os.path.abspath(addon_dir)
    lua = lua51.LuaRuntime(encoding=None)
    errors = 0
    pascal_reads = {}
    total_lines = 0
    files = toc_files(addon_dir)
    for fn in files:
        path = os.path.join(addon_dir, fn)
        with open(path, "rb") as fh:
            src = fh.read()
        total_lines += src.count(b"\n") + 1
        hits, err = dump_globals(lua, src, fn)
        if err:
            print("ERROR  %s: %s" % (fn, err))
            errors += 1
            continue
        file_errs = 0
        for kind, name, line in hits:
            if name is None:
                continue
            if kind == "SET":
                if not any(re.match(p, name) for p in ALLOWED_GLOBAL_WRITE_PATTERNS):
                    print("ERROR  %s:%d  writes global '%s' (missing 'local'?)" % (fn, line, name))
                    file_errs += 1
            else:
                if name in FORBIDDEN_GLOBALS:
                    print("ERROR  %s:%d  '%s' does not exist in the WoW client" % (fn, line, name))
                    file_errs += 1
                elif name[0].islower() or name[0] == "_" and name != "_G":
                    if name not in KNOWN_LOWER_GLOBALS:
                        print("ERROR  %s:%d  reads unknown global '%s' (typo or unbound local?)" % (fn, line, name))
                        file_errs += 1
                else:
                    pascal_reads.setdefault(name, set()).add(fn)
        errors += file_errs
        print("%-5s  %-20s %s" % ("OK" if file_errs == 0 else "FAIL", fn, "" if file_errs == 0 else "(%d issues)" % file_errs))

    if "-v" in sys.argv or "--api" in sys.argv:
        print("\nWoW API / constant globals referenced (review for typos):")
        for name in sorted(pascal_reads):
            print("  %-40s %s" % (name, ", ".join(sorted(pascal_reads[name]))))

    print("\n%d files, %d lines, %d errors" % (len(files), total_lines, errors))
    sys.exit(1 if errors else 0)


if __name__ == "__main__":
    main()
