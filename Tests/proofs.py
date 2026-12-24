#!/usr/bin/env python3
"""Proofs, not tries: Z3 looks for any case at all that breaks a rule, and finds none, or shows it.

  MACBRIDGE_WALL=/tmp/wall.json scripts/build.sh test     writes down a real wall, exactly as macOS gets it
  pip install z3-solver && python3 Tests/proofs.py /tmp/wall.json
"""
import json, re, sys
import re._parser as sre
from z3 import *

failed = 0
def prove(name, claim, *given):
    global failed; s = Solver(); s.set('timeout', 120_000); s.add(*given, Not(claim)); r = s.check()
    print(f"{'proved ' if r == unsat else 'BROKEN ' if r == sat else 'UNKNOWN'}  {name}" + (f"\n         {s.model()}" if r == sat else '')); failed += r != unsat

# ── 1. The gate. For any number of agents, calls and steps, in any order: a yes that's used was given, and nothing was taken back since the call came in.
Agent = DeclareSort('Agent'); me = Const('me', Agent)
def state(n): return (Bool('shut' + n), Int('shuts' + n), Array('losses' + n, Agent, IntSort()), Bool('clean' + n))     # `clean` is the rule itself: nothing was taken back. The gate doesn't know it, it only counts
shuts0, losses0 = Ints('shuts0 losses0'); (shut, shuts, losses, clean), (shut_, shuts_, losses_, clean_) = state(''), state('_'); who = Const('who', Agent)
inv = lambda s, c, l, k: And(c >= shuts0, l[me] >= losses0, k == And(c == shuts0, l[me] == losses0))      # the numbers only go up, and they stand still exactly as long as nothing was taken back
steps = {'shut the gate or make a rule tighter': And(shuts_ == shuts + 1, losses_ == losses, clean_ == False), 'open the gate': And(shut_ == False, shuts_ == shuts, losses_ == losses, clean_ == clean),
         'take something back from anybody': And(shut_ == shut, shuts_ == shuts, losses_ == Store(losses, who, losses[who] + 1), clean_ == And(clean, who != me)), 'give more, or anything else': And(shut_ == shut, shuts_ == shuts, losses_ == losses, clean_ == clean)}
prove('gate: it starts right', inv(shut, shuts, losses, clean), shuts == shuts0, losses[me] == losses0, clean == True)
for n, t in steps.items(): prove(f'gate: stays right after "{n}"', inv(shut_, shuts_, losses_, clean_), inv(shut, shuts, losses, clean), t)
used = And(Not(shut), shuts == shuts0, losses[me] == losses0)      # Gate.still
prove('gate: what happens was allowed until the last moment', And(clean, Not(shut)), inv(shut, shuts, losses, clean), used)
prove('gate: and what may happen is never stopped for nothing', used, inv(shut, shuts, losses, clean), clean, Not(shut))

# ── 2. Paths. `inside` as in Places.swift, for texts of any length.
def inside(p, r): return Or(p == r, PrefixOf(Concat(r, StringVal('/')), p))
a, b, c, p = Strings('a b c p'); ok = lambda *x: [And(PrefixOf(StringVal('/'), v), Not(SuffixOf(StringVal('/'), v))) for v in x]
prove('paths: a folder in a folder in a folder is in the first one', inside(a, c), *ok(a, b, c), inside(a, b), inside(b, c))
prove('paths: two folders in each other are the same', a == b, *ok(a, b), inside(a, b), inside(b, a))
prove('paths: /work2 is not in /work', Not(inside(Concat(a, StringVal('2')), a)), *ok(a))
prove('paths: the folders around one place are around each other', Or(inside(b, c), inside(c, b)), *ok(b, c), inside(a, b), inside(a, c))

# ── 3. The wall, read from the very text that macOS gets. For every path there is.
if len(sys.argv) > 1:
    w = json.load(open(sys.argv[1])); w['open'] = [w['library'] + '/' + x for x in w['open']]; w['support'], w['trash'] = [w['support']], [w['trash']]; P = String('path')
    def parse(t):
        out, stack = None, []
        for m in re.finditer(r'#?"((?:[^"\\]|\\.)*)"|([()])|([^\s()"]+)', t):
            if m[2] == '(': stack.append([])
            elif m[2] == ')':
                x = stack.pop()
                if stack: stack[-1].append(x)
                else: yield x
            else: stack[-1].append(m[1] if m[1] is not None else m[3])
    un = lambda s: re.sub(r'\\(["\\])', r'\1', s)
    anychar = Union(Range('\x01', '\x09'), Range('\x0b', '~'), Range('\x80', '\xff'))
    def rx(tree):       # a macOS pattern as a Z3 one. It may match anywhere, so what's around it is added below
        parts, first, last = [], False, False
        for op, v in tree:
            if op is sre.LITERAL: parts.append(Re(chr(v)))
            elif op is sre.NOT_LITERAL: parts.append(Intersect(anychar, Complement(Re(chr(v)))))
            elif op is sre.IN:
                neg = v[0][0] is sre.NEGATE; s = [Range(chr(x[0]), chr(x[1])) if o is sre.RANGE else Re(chr(x)) for o, x in v if o is not sre.NEGATE]; u = Union(*s) if len(s) > 1 else s[0]
                parts.append(Intersect(anychar, Complement(u)) if neg else u)
            elif op is sre.SUBPATTERN: parts.append(rx(v[3])[0])
            elif op is sre.BRANCH: parts.append(Union(*[branch(x) for x in v[1]]))
            elif op is sre.MAX_REPEAT: parts.append(Star(rx(v[2])[0]))
            elif op is sre.AT: first |= v is sre.AT_BEGINNING; last |= v is sre.AT_END
            else: raise SystemExit(f'unknown in a pattern: {op}')
        parts = parts or [Re('')]; return Concat(*parts) if len(parts) > 1 else parts[0], first, last
    def branch(x): r, f, l = rx(x); return r
    everything = Star(Range('\x01', '\xff'))
    def match(f):
        kind, v = f[0], un(f[1]) if f[0] != 'regex' else f[1]
        if kind == 'subpath': return inside(P, StringVal(v))
        if kind == 'literal': return P == StringVal(v)
        if kind == 'regex':
            v = v.replace('(/|$)', '/')       # .git/hooks itself is asked about on its own below
            r, first, last = rx(sre.parse(v)); return InRe(P, Concat(*([] if first else [everything]) + [r] + ([] if last else [everything]))) if not (first and last) else InRe(P, r)
        return None
    rules = [x for x in parse(w['profile']) if x and x[0] in ('allow', 'deny')]
    def allowed(op):        # the last rule that fits wins
        say = BoolVal(False)
        for r in rules:
            ops = [o for o in r[1:] if isinstance(o, str)]; fits = [match(f) for f in r[1:] if isinstance(f, list)]
            if any(o == 'default' or o == op or o.endswith('*') and op.startswith(o[:-1]) for o in ops) and None not in fits: say = If(Or(*fits) if fits else BoolVal(True), BoolVal(r[0] == 'allow'), say)
        return say
    read, write, unlink = allowed('file-read-data'), allowed('file-write-data'), allowed('file-write-unlink'); In = lambda n: Or(*[inside(P, StringVal(x)) for x in w[n]]) if w[n] else BoolVal(False); path = PrefixOf(StringVal('/'), P)
    names = InRe(P, Concat(everything, Re('/'), Union(*[Re(n) for n in w['names']] + [Concat(Star(Intersect(anychar, Complement(Re('/')))), Re(e)) for e in w['ends']])))
    above = {'/'.join(x.split('/')[:i]) for x in w['guarded'] + w['secret'] + w['closed'] + w['writable'] + w['trash'] for i in range(2, x.count('/') + 2)}
    tmp = Or(inside(P, StringVal('/private/tmp')), inside(P, StringVal(w['temp'])))
    for n, claim in {'nothing private can be read': Implies(Or(In('secret'), names), Not(read)), "nor MacBridge's own data": Implies(In('support'), Not(read)), 'nor what is closed': Implies(In('closed'), Not(read)),
        'nor anything in Library that is not a tool folder': Implies(And(inside(P, StringVal(w['library'])), P != StringVal(w['library']), Not(In('open'))), Not(read)),
        'nothing outside the project can be written': Implies(And(write, path), Or(In('writable'), tmp, InRe(P, Concat(Re('/dev/'), everything)))), 'nothing guarded can be written': Implies(Or(In('guarded'), In('trash'), In('support'), In('closed'), In('secret'), names), Not(write)),
        'nor deleted': Implies(Or(In('guarded'), In('trash'), In('support'), In('closed'), In('secret'), names), Not(unlink)), 'a folder above a guarded one stays where it is': Implies(Or(*[P == StringVal(x) for x in above]), Not(unlink))}.items(): prove('wall: ' + n, claim)
print('All proved.' if not failed else f'{failed} not proved.'); sys.exit(bool(failed))
