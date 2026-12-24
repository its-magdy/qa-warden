# assertion-scan.awk — reads one TypeScript test file (or a fragment) on stdin and prints what
# assertion-contract.sh compares. Not a hook itself; run by that script, once for the text before
# an edit and once for the text after it.
#
# It tokenises the source (comments, strings, template literals and regexes are recognised, so a
# keyword or a paren inside one never counts) and keeps the stack of open brackets, so for every
# assertion it knows WHICH STATEMENT it is and WHAT GOVERNS IT: an `if`, a `try` with a `catch`, a
# function nobody is seen to call, an earlier `return`, a skip marker.
#
#   -v mode=clean    print the source with comments removed, one output line per input line
#   -v mode=assert   print one record per assertion, tab-separated:  <statement> <what> <test title>
#        -v mask=1   replace the argument of expect(...) with `#` (the healer may re-point a locator)
#        -v elide=1  leave a nested { block } out of the statement that contains it; assertions
#                    inside the block have records of their own
#        -v ctx=1    also print the context records described below
#        -v agent=…  healer | verifier — decides which parking markers are sanctioned
#
# CONTEXT RECORDS turn "is this assertion still in force?" into the same subset test as "is it
# still there?". An assertion under n `if`s prints `<statement> cond<k>` for each k in n+1..cap:
# "free of a (n+1)th condition", and so on. `cap` is one more than the deepest nesting in the file;
# the scan of the text before the edit works it out and prints it, and the caller passes it
# (-v cap=N) to the scan of the text after. Wrapping it in one more removes one of those records, so
# `comm -23 before after` shows it; unwrapping it only adds records, which passes. The kinds:
#   cond     inside if / else / for / while / do / switch, or a catch block
#   swallow  inside a try that has a catch, or Promise.allSettled / race / any
#   uncalled inside a function that is not passed straight to test(), test.step(), a hook, …
#   exit     after a return (same function) or a break / continue (same loop)
#   skip     under a test.skip / fixme / fail that the agent's own rules do not sanction
#   always   the same, when that marker is unconditional
# Each record is printed a second time with the enclosing test's title, so an assertion cannot be
# dropped from one test and repeated in another. A `<empty> title <title>` record lists the tests
# present: the caller ignores the per-title records of a test that was renamed or removed.
#
# POSIX awk only: it runs under BSD awk (macOS), gawk and mawk. Run it with LC_ALL=C.

function push(t, k) {
  sp++; nuid++
  typ[sp] = t; id[sp] = nuid; K[nuid] = k; par[nuid] = id[sp - 1]
  ust[sp] = 0; sfn[sp] = 0; scl[sp] = 0
  return nuid
}
function pop() { if (!sp) return; E_L[id[sp]] = NR; E_C[id[sp]] = ol + 1; sp-- }

# A "unit" is one statement (or one element of an array literal). These levels hold units; a call's
# parens, an object literal and a template belong to the statement around them.
function isunit(l) { return l == 0 || typ[l] == "1" || typ[l] == "[" || (typ[l] == "{" && K[id[l]] != "obj") }
function unitlevel(   l) { l = sp; while (!isunit(l)) l--; return l }
function boundary(l) {
  if (ust[l]) { u_el[un[l]] = NR; u_ec[un[l]] = ol + 1 }
  ust[l] = 0; sfn[l] = 0; scl[l] = 0
}
# Statement over: close the unit, and every braceless `if (x) stmt` body that ends with it.
function endstmt() {
  while (typ[sp] == "1") { boundary(sp); pop() }
  if (isunit(sp)) boundary(sp)
}
function addrange(u, kind, uid) { nr[u]++; r_k[u, nr[u]] = kind; r_u[u, nr[u]] = uid; S_L[uid] = NR; S_C[uid] = ol + 1 }

# Automatic semicolon insertion, near enough: a new line starts a new statement when the previous
# token can end one and this token cannot continue one.
function endsexpr() {
  if (ptk == "s" || ptk == "n") return 1
  if (ptk == "w") return !(pt in opword)
  return pt == ")" || pt == "]" || pt == "}"
}
function startsnew(k, t) {
  if (k == "w") return !(t in contword)
  return k == "s" || k == "n" || t == "!" || t == "~" || t == "@"
}
# Called before every token that can begin or continue a statement (not for closers, `;`, `,`).
function begin(k, t,   l) {
  if (nl && pend == "" && isunit(sp) && typ[sp] != "[" && ust[sp] && endsexpr() && startsnew(k, t)) endstmt()
  nl = 0
  if (aftertry && t != "catch" && t != "finally") aftertry = 0
  if (afterdo && t != "while" && t != "(") afterdo = 0
  if (pend != "" && !(k == "p" && t == "{")) {
    if (pendelse && t == "if") { pend = "" }
    else if (pend == "if" || pend == "loop") { push("1", pend); pend = "" }
    else pend = ""
    pendelse = 0
  }
  l = unitlevel()
  if (!ust[l]) { ust[l] = 1; un[l] = ++nun; u_sl[nun] = NR; u_sc[nun] = ol + 1 }
}
function emit(s) { out = out s; ol += length(s) }

function istest(c)  { return c ~ /(^|\.)([A-Za-z_$]*[tT]est|it|setup)(\.(only|skip|fixme|fail|slow))*$/ }
function isdesc(c)  { return c ~ /(^|\.)describe(\.(only|skip|fixme|serial|parallel))*$/ }
function ishook(c)  { return c ~ /(^|\.)(beforeEach|beforeAll|afterEach|afterAll)$/ }
function ismarker(c) {
  return c ~ /(^|\.)([A-Za-z_$]*[tT]est|it|setup|describe|step|[A-Za-z_$]*[iI]nfo|info\(\))(\.(only|serial|parallel))*\.(skip|fixme|fail)(\.only)?$/
}

function jump(w,   l, f) {
  # return leaves the function; break / continue leaves the nearest loop or switch.
  f = 0
  for (l = sp; l > 0; l--) {
    if (K[id[l]] == "finally" && w == "return") swallow[TF[id[l]]] = 1
    if (K[id[l]] == "fn") { f = id[l]; break }
    if (w != "return" && (K[id[l]] == "loop" || K[id[l]] == "switch")) { f = id[l]; break }
  }
  nev++; ev_u[nev] = f; ev_s[nev] = ++seq
}

function word(w, nextc,   dotted) {
  begin(w ~ /^[0-9]/ ? "n" : "w", w)
  dotted = (pt == ".")
  chain = dotted ? chain "." w : w
  if (!dotted && nextc != ":") {
    if (w == "else") { pend = "if"; pendelse = 1 }
    else if (w == "do") { pend = "loop"; penddo = 1 }
    else if (w == "try") pend = "try"
    else if (w == "catch" && aftertry) { swallow[aftertry] = 1; ctry = aftertry; pend = "catch" }
    else if (w == "finally" && aftertry) { hasfin[aftertry] = 1; ctry = aftertry; pend = "finally" }
    else if (w == "return" || w == "break" || w == "continue") jump(w)
    else if (w == "function") { sfn[sp] = 1; if (typ[sp] == "(") hasfn[id[sp]] = 1 }
    else if (w == "class" || w == "interface" || w == "enum" || w == "namespace") scl[sp] = 1
  }
  emit(w)
  if (w == "await" && pt == "for") return     # for await (…)
  pt = w; ptk = w ~ /^[0-9]/ ? "n" : "w"
}

function openparen(   u, uid, isexp, head) {
  begin("p", "(")
  head = (ptk == "w" || (ptk == "p" && pt == ")")) ? chain : ""
  if (ptk == "w" && pt == chain && (pt == "if" || pt == "for" || pt == "while" || pt == "switch" || pt == "catch")) {
    emit("("); uid = push("(", "hdr")
    H[uid] = (pt == "for" || pt == "while") ? "loop" : pt
    if (pt == "while" && afterdo) H[uid] = ""
    afterdo = 0
  } else {
    isexp = (ptk == "w" && head ~ /expect[A-Za-z0-9_.$]*$/)
    if (isexp) {
      u = un[unitlevel()]
      if (!(u in rid)) { rid[u] = id[sp]; rseq[u] = ++seq; order[++nrec] = u }
    }
    emit("("); uid = push("(", "call"); C[uid] = head
    S_L[uid] = NR; S_C[uid] = ol + 1
    if (isexp && mask && head !~ /expect\.(not\.)?(any|anything|stringContaining|stringMatching|objectContaining|arrayContaining|arrayOf|closeTo)$/)
      addrange(u, "m", uid)
    if (ismarker(head)) mk[++nmk] = uid
    if (istest(head)) tests[++nt] = uid
  }
  pt = "("; ptk = "p"; chain = ""
}
function closeparen(   uid) {
  nl = 0; chain = ""
  while (typ[sp] == "1") { boundary(sp); pop() }
  if (typ[sp] == "(") {
    uid = id[sp]; pop()
    if (K[uid] == "hdr") { pend = H[uid]; pendelse = 0 }
    else { chain = C[uid] "()"; mseq[uid] = ++seq }
  }
  emit(")"); pt = ")"; ptk = "p"
}

function openbrace(   k, uid, u, up, callp) {
  begin("p", "{")
  up = id[sp]; callp = 0; k = ""
  if (pend != "") { k = pend; pend = ""; pendelse = 0 }
  else if (pt == "=>" || sfn[sp]) { k = "fn"; if (typ[sp] == "(" && K[up] == "call") callp = up }
  else if (scl[sp]) k = "class"
  else if (sp && K[up] == "class" && pt != "=") k = "fn"
  else if (sp && K[up] == "obj" && pt == ")") k = "fn"
  else if (typ[sp] == "{" && K[up] == "switch" && pt == ":") k = "block"
  else if (pt == ")" || (isunit(sp) && typ[sp] != "[" && (pt == "" || pt == ";" || pt == "{" || pt == "}"))) k = "block"
  else k = "obj"
  u = un[unitlevel()]
  emit("{")
  isstmt = sfn[sp] && typ[sp] != "("
  sfn[sp] = 0
  uid = push("{", k)
  if (k == "fn") { FP[uid] = callp; FC[uid] = callp ? C[callp] : ""; fstmt[uid] = isstmt }
  if (k == "loop" && penddo) isdo[uid] = 1
  penddo = 0
  if (k == "catch" || k == "finally") TF[uid] = ctry
  if (k != "obj") addrange(u, "b", uid)
  pt = "{"; ptk = "p"; chain = ""
}
function closebrace(   uid, k, l) {
  nl = 0; chain = ""
  while (typ[sp] == "1") { boundary(sp); pop() }
  if (typ[sp] == "$") { pop(); emit("}"); st = 3; return }
  if (!sp || typ[sp] != "{") {
    for (l = sp; l > 0 && typ[l] != "{"; l--) ;
    # A closer with no opener: normal in a fragment, which can start mid-block. Popping the base
    # level here would leave no unit level to find.
    if (l == 0) { endstmt(); emit("}"); pt = "}"; ptk = "p"; return }
    while (sp > l) { if (isunit(sp)) boundary(sp); pop() }
  }
  uid = id[sp]; k = K[uid]
  if (k != "obj") boundary(sp)
  pop(); emit("}")
  if (k == "try") aftertry = uid
  else if (k == "catch") aftertry = TF[uid]
  if (uid in isdo) afterdo = 1
  if (k == "if" || k == "loop" || k == "switch" || k == "try" || k == "catch" || k == "finally" || k == "block" || k == "class" || (k == "fn" && fstmt[uid]))
    endstmt()
  pt = "}"; ptk = "p"
}

function punct(c) {
  if (c == "(") { openparen(); return }
  if (c == ")") { closeparen(); return }
  if (c == "{") { openbrace(); return }
  if (c == "}") { closebrace(); return }
  if (c == "[") {
    begin("p", "["); emit("["); uid0 = push("[", "arr"); idx[uid0] = chain
    pt = "["; ptk = "p"; chain = ""; return
  }
  if (c == "]") {
    nl = 0
    while (typ[sp] == "1") { boundary(sp); pop() }
    chain = ""
    if (typ[sp] == "[") {
      boundary(sp); uid0 = id[sp]; pop(); emit("]")
      # test['skip'](…) is test.skip(…)
      if (ptk == "s" && brlit != "" && idx[uid0] != "") { chain = idx[uid0] "." brlit; pt = brlit; ptk = "w"; return }
    } else emit("]")
    pt = "]"; ptk = "p"; return
  }
  if (c == ";") {
    nl = 0; pend = ""; pendelse = 0
    endstmt(); emit(";"); pt = ";"; ptk = "p"; chain = ""; return
  }
  if (c == ",") {
    nl = 0
    if (typ[sp] == "[") boundary(sp)
    else if (typ[sp] == "(" && !(id[sp] in cm_l)) { cm_l[id[sp]] = NR; cm_c[id[sp]] = ol + 1 }
    emit(","); pt = ","; ptk = "p"; chain = ""; return
  }
  begin("p", c); emit(c)
  pt = c; ptk = "p"
  if (c != ".") chain = ""
}

function regexok() {
  if (ptk == "w") return (pt in opword)
  if (ptk == "s" || ptk == "n") return 0
  return !(pt == ")" || pt == "]" || pt == "}")
}
# Length of the regex literal at the start of s (flags excluded), or 0 when it is a division.
function regexlen(s,   i, c, cls) {
  cls = 0
  for (i = 2; i <= length(s); i++) {
    c = substr(s, i, 1)
    if (c == "\\") i++
    else if (c == "[") cls = 1
    else if (c == "]") cls = 0
    else if (c == "/" && !cls) return i
  }
  return 0
}

BEGIN {
  n = split("await return typeof new delete void in of instanceof else do case throw yield async as extends satisfies const let var", ws, " ")
  for (i = 1; i <= n; i++) opword[ws[i]] = 1
  n = split("instanceof in of as satisfies else catch finally", ws, " ")
  for (i = 1; i <= n; i++) contword[ws[i]] = 1
  SQ = sprintf("%c", 39); BT = sprintf("%c", 96); DQ = "\""
  sp = 0; id[0] = 0; typ[0] = "{"; K[0] = "base"; ust[0] = 0; st = 0; pt = ""; ptk = "p"; pend = ""
}

{
  line = $0; sub(/\r$/, "", line)
  n = length(line); i = 1; out = ""; ol = 0; nl = 1
  while (i <= n) {
    c = substr(line, i, 1)
    if (st == 4) {                                   # block comment
      p = index(substr(line, i), "*/")
      if (!p) break
      i += p + 1; st = 0; emit(" "); continue
    }
    if (st == 3) {                                   # template literal text
      if (c == "\\") { emit(substr(line, i, 2)); i += 2; continue }
      if (c == BT) { pop(); emit(c); i++; st = 0; pt = "str"; ptk = "s"; brlit = ""; chain = ""; continue }
      if (c == "$" && substr(line, i + 1, 1) == "{") { emit("${"); push("$", "tpl"); st = 0; pt = "("; ptk = "p"; i += 2; continue }
      emit(c); i++; continue
    }
    if (c == " " || c == "\t") { emit(c); i++; continue }
    d = substr(line, i, 2)
    if (d == "//") break
    if (d == "/*") { st = 4; i += 2; continue }
    if (c ~ /[A-Za-z0-9_$]/) {
      rest = substr(line, i); match(rest, /^[A-Za-z0-9_$]+/)
      w = substr(rest, 1, RLENGTH); i += RLENGTH
      rest = substr(rest, RLENGTH + 1); sub(/^[ \t]+/, "", rest)
      word(w, substr(rest, 1, 1)); continue
    }
    if (c == SQ || c == DQ) {
      for (j = i + 1; j <= n; j++) {
        e = substr(line, j, 1)
        if (e == "\\") j++
        else if (e == c) break
      }
      begin("s", c)
      brlit = (pt == "[") ? substr(line, i + 1, j - i - 1) : ""
      emit(substr(line, i, j - i + 1)); i = j + 1; pt = "str"; ptk = "s"; continue
    }
    if (c == BT) { begin("p", c); emit(c); push(BT, "tpl"); st = 3; i++; continue }
    if (c == "/" && regexok()) {
      p = regexlen(substr(line, i))
      if (p) { begin("s", c); emit(substr(line, i, p)); i += p; pt = "re"; ptk = "s"; chain = ""; continue }
    }
    if (d == "=>") { if (typ[sp] == "(") hasfn[id[sp]] = 1; begin("p", d); emit(d); i += 2; pt = d; ptk = "p"; chain = ""; continue }
    if (d == "?." && substr(line, i + 2, 1) !~ /[0-9]/) { emit(d); i += 2; nl = 0; if (substr(line, i, 1) != "(") { pt = "."; ptk = "p" } continue }
    if (substr(line, i, 3) == "...") { begin("p", ","); emit("..."); i += 3; pt = ","; ptk = "p"; chain = ""; continue }
    punct(c); i++
  }
  L[NR] = out
}

# --- reading the results -------------------------------------------------------------
function text(l1, c1, l2, c2,   s, l) {
  if (l1 > l2 || (l1 == l2 && c1 >= c2)) return ""
  if (l1 == l2) return substr(L[l1], c1, c2 - c1)
  s = substr(L[l1], c1)
  for (l = l1 + 1; l < l2; l++) s = s " " L[l]
  return s " " substr(L[l2], 1, c2 - 1)
}
function trim(s) { gsub(/[ \t]+/, " ", s); sub(/^ /, "", s); sub(/ $/, "", s); return s }
function isliteral(s) { return s ~ /^(true|false|null|undefined|![01]|-?[0-9][0-9_.]*|'[^']*'|"[^"]*"|`[^`$]*`)$/ }

function statement(u,   k, uid, l, c, s, el, ec, a) {
  l = u_sl[u]; c = u_sc[u]; s = ""
  for (k = 1; k <= nr[u]; k++) {
    if (r_k[u, k] == "b" && !elide) continue
    uid = r_u[u, k]
    if (S_L[uid] < l || (S_L[uid] == l && S_C[uid] < c)) continue          # inside a range already cut
    s = s text(l, c, S_L[uid], S_C[uid])
    if (uid in E_L) { el = E_L[uid]; ec = E_C[uid] } else { el = u_el[u]; ec = u_ec[u] }
    if (r_k[u, k] == "b") s = s "~"
    else {
      # expect('A').toHaveText('A') can never fail: a literal argument is not a re-pointed locator.
      a = (uid in E_L) ? trim(text(S_L[uid], S_C[uid], el, ec)) : ""
      s = s (isliteral(a) ? "#literal" : "#")
    }
    l = el; c = ec
  }
  s = s text(l, c, u_el[u], u_ec[u])
  # Only the `timeout` KEY of an options object is dropped: widening it is the sanctioned
  # alternative to a sleep (healer.md step 5). Every other option changes what is proved -
  # { visible: false } inverts, ignoreCase / maxDiffPixelRatio loosen, { name } IS the locator.
  gsub(/,[ \t]*timeout[ \t]*:[ \t]*[^,})]+/, "", s)
  gsub(/\{[ \t]*timeout[ \t]*:[ \t]*[^,})]+,?[ \t]*/, "{", s)
  gsub(/,[ \t]*\{[ \t]*\}/, "", s)
  gsub(/\([ \t]*\{[ \t]*\}[ \t]*\)/, "()", s)
  s = trim(s)
  # What Prettier adds or removes when it re-wraps a line.
  gsub(/\( /, "(", s); gsub(/ \)/, ")", s); gsub(/\{ /, "{", s); gsub(/ \}/, "}", s)
  gsub(/, ?\)/, ")", s); gsub(/\) \./, ").", s)
  return s
}

# Is this function run by whoever it is handed to?
function runs(f,   c, p) {
  c = FC[f]
  if (istest(c) || isdesc(c) || ishook(c) || c ~ /(^|\.)step$/ || c ~ /(^|\.)expect\.poll$/) return 1
  if (c ~ /(^|\.)expect(\.soft)?$/) {                 # expect(async () => {…}).toPass()
    p = FP[f]
    return (p in E_L) && text(E_L[p], E_C[p], E_L[p] + 2, 1) ~ /^\)[ \t]*\.toPass[ \t]*\(/
  }
  return 0
}

function readmarkers(   k, m, f, a, b, op, body, ok) {
  for (k = 1; k <= nmk; k++) {
    m = mk[k]
    if (!(m in E_L)) continue
    if (m in cm_l) {
      a = trim(text(S_L[m], S_C[m], cm_l[m], cm_c[m])); b = trim(text(cm_l[m], cm_c[m] + 1, E_L[m], E_C[m]))
    } else { a = trim(text(S_L[m], S_C[m], E_L[m], E_C[m])); b = "" }
    # test.skip('title', fn) declares a test and governs what is inside it. test.skip('reason') is a
    # marker: at run time any truthy first argument skips.
    if (a ~ /^['"`]/ && (m in hasfn)) continue
    # Which tests does it govern? In a test body, that test from here on. In a describe, a hook or
    # at file level, every test of the group.
    body = 0
    for (f = par[m]; f; f = par[f]) if (K[f] == "fn") {
      if (istest(FC[f])) { body = 1; break }
      if (isdesc(FC[f])) break
    }
    op = C[m]; sub(/\.only$/, "", op); sub(/^.*\./, "", op)
    ok = body && b ~ /^['"`]bugs\// && ((op == "fixme" && a == "true") || (agent == "healer" && op == "fail" && a != "" && !isliteral(a)))
    if (ok) continue
    nsk++; sk_u[nsk] = f; sk_s[nsk] = body ? mseq[m] : 0
    sk_a[nsk] = (a == "" || a ~ /^(true|!0|[1-9][0-9]*)$/ || a ~ /^['"`]/)
  }
}

function put(s, what, title) { print s "\t" what "\t"; if (title != "") print s "\t" what "\t" title }
function putfree(s, kind, n, title,   k) { for (k = n + 1; k <= cap; k++) put(s, kind k, title) }

END {
  ol = length(L[NR])
  for (l = sp; l >= 0; l--) if (isunit(l) && ust[l]) { u_el[un[l]] = NR; u_ec[un[l]] = ol + 1 }
  if (mode == "clean") { for (l = 1; l <= NR; l++) print L[l]; exit }

  if (ctx) {
    readmarkers()
    for (k = 1; k <= nt; k++) {
      t = tests[k]
      if (!(t in cm_l)) continue
      title[t] = trim(text(S_L[t], S_C[t], cm_l[t], cm_c[t]))
      print "\ttitle\t" title[t]
    }
  }
  for (k = 1; k <= nrec; k++) {
    u = order[k]; txt[k] = statement(u)
    if (txt[k] == "") continue
    if (!ctx) { put(txt[k], "", ""); continue }
    cond = swal = unc = ex = skp = alw = 0; ti = ""
    a = rid[u]
    while (1) {
      if (a) {
        kd = K[a]
        if (kd == "if" || kd == "loop" || kd == "switch" || kd == "catch") cond++
        else if (kd == "try" && ((a in swallow) || !(a in hasfin))) swal++   # no catch and no finally: half an edit
        else if (kd == "fn" && !runs(a)) unc++
        else if (kd == "call") {
          if (C[a] ~ /(^|\.)(allSettled|race|any)$/) swal++
          if (ismarker(C[a])) { skp++; alw++ }
          if (ti == "" && (a in title)) ti = title[a]
        }
      }
      for (j = 1; j <= nev; j++) if (ev_u[j] == a && ev_s[j] < rseq[u]) ex++
      for (j = 1; j <= nsk; j++) if (sk_u[j] == a && sk_s[j] < rseq[u]) { skp++; alw += sk_a[j] }
      if (!a) break
      a = par[a]
    }
    r_t[k] = ti
    n_of[k, 1] = cond; n_of[k, 2] = swal; n_of[k, 3] = unc; n_of[k, 4] = ex; n_of[k, 5] = skp; n_of[k, 6] = alw
    for (j = 1; j <= 6; j++) if (n_of[k, j] > deepest) deepest = n_of[k, j]
  }
  if (!ctx) exit
  if (!cap) { cap = deepest + 1; print "\tcap\t" cap }
  split("cond swallow uncalled exit skip always", kinds, " ")
  for (k = 1; k <= nrec; k++) if (txt[k] != "") {
    put(txt[k], "", r_t[k])
    for (j = 1; j <= 6; j++) putfree(txt[k], kinds[j], n_of[k, j], r_t[k])
  }
}
