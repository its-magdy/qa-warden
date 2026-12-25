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
#   -v mode=calls    print one line per network-stub or fake-clock call: `.route(`, `.clock.runFor`, and per
#                    test.fail / fixme / skip, called or only named: `marker test.fail`
#   -v mode=parked   print one line per parked test or group, for doctor Check 11d (see parked())
#   -v mode=lint     print one line per construct spec-lint.sh bans (see lint())
#   -v mode=list     print every test and every assertion with its line, for the diff of a whole branch
#                    (skills/review/scripts/assertion-diff.mjs; see list())
#        -v also="…"  names, blank-separated, of further helpers whose call is an assertion
#   -v mode=assert   print the records described below, tab-separated
#        -v mask=1   replace the argument of expect(...) with `#` (the healer may re-point a locator);
#                    of an expect…() helper, only its locators (see firstarg())
#        -v ctx=1    also print the context counts and the per-test records
#        -v agent=…  healer | verifier — only the verifier has a parking marker of its own (step 8b)
#
# A RECORD is  <statement> <test> <kind> <n>.  With an empty <kind> it says the assertion is there.
# Otherwise it says how many things of that kind stand between the assertion and failing the test
# (no record means none):
#   cond     if / else / for / while / do / switch, or a catch block, around it
#   swallow  a try with a catch around it, a .catch() on a call around it, Promise.allSettled / race /
#            any, or a test.step / Promise.all that nothing awaits
#   uncalled functions around it that are not passed straight to test(), test.step(), a hook, …
#   exit     a return before it (same function), a break / continue before it (same loop)
#   skip     test.skip / fixme / fail markers over it that the agent's own rules do not sanction
#   always   the same, when that marker is unconditional
# An edit may lower a count and may add assertions; assertion-contract.sh denies a missing record and
# a raised count.
#
# <test> is empty (the whole file), `#<n>` (the n-th test in the file) or `=<describe> > <title>`,
# so an assertion cannot leave one test and turn up in another. The caller uses the numbers when
# the edit keeps the number of tests, else the titles that are still there; two extra record kinds,
# `count` and `title`, tell it which.
#
# Blanks and commas inside a string are printed as \004 \005 \006, so tidying the code between
# tokens never touches a literal. The caller turns them back for display.
#
# POSIX awk only: it runs under BSD awk (macOS), gawk and mawk. Run it with LC_ALL=C.

function push(t, k) {
  sp++; nuid++
  typ[sp] = t; id[sp] = nuid; K[nuid] = k; par[nuid] = id[sp - 1]
  ust[sp] = 0; sfn[sp] = 0; sgen[sp] = 0; scl[sp] = 0; tmo[sp] = 0
  return nuid
}
function pop() { if (!sp) return; E_L[id[sp]] = NR; E_C[id[sp]] = ol + 1; sp-- }

# A "unit" is one statement (or one element of an array literal). These levels hold units; a call's
# parens, an object literal and a template belong to the statement around them.
function isunit(l) { return l == 0 || typ[l] == "1" || typ[l] == "[" || (typ[l] == "{" && K[id[l]] != "obj") }
function unitlevel(   l) { l = sp; while (!isunit(l)) l--; return l }
function boundary(l) {
  if (ust[l]) { u_el[un[l]] = NR; u_ec[un[l]] = ol + 1; u_tl[un[l]] = tl }
  ust[l] = 0; sfn[l] = 0; sgen[l] = 0; scl[l] = 0
}
# Statement over: close the unit, and every braceless `if (x) stmt` body that ends with it.
function endstmt() {
  while (typ[sp] == "1") { boundary(sp); pop() }
  if (isunit(sp)) boundary(sp)
}
# The text of a string, template or regex, with its blanks and commas out of reach of the tidying.
function quoted(t) { gsub(/ /, "\004", t); gsub(/\t/, "\005", t); gsub(/,/, "\006", t); return t }
function endtimeout() { if (tmo[sp]) { E_L[tmo[sp]] = NR; E_C[tmo[sp]] = ol + 1; tmo[sp] = 0 } }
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
  l = unitlevel(); fresh = !ust[l]
  if (!ust[l]) { ust[l] = 1; un[l] = ++nun; u_in[nun] = id[l]; u_sl[nun] = NR; u_sc[nun] = ol + 1 }
}
# tl: the line of the last token. Without semicolons a statement only ends where the next one starts.
function emit(s) { out = out s; ol += length(s); if (s != " " && s != "\t") tl = NR }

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
    if (K[id[l]] == "finally") swallow[TF[id[l]]] = 1
    if (K[id[l]] == "fn") { f = id[l]; break }
    if (w != "return" && (K[id[l]] == "loop" || (K[id[l]] == "switch" && w == "break"))) { f = id[l]; break }
  }
  ev_s[f, ++nev[f]] = ++seq
  if (w == "return") ret_u[f, ++nret[f]] = un[unitlevel()]
}

# Every test.fail / fixme / skip in the code, called in place or only named (const f = test.fail).
function markerref() { if (ismarker(chain)) calls[++ncalls] = "marker " chain }

# page.clock.runFor, page.clock["runFor"]
function member() { if (chain ~ /\.clock\.[A-Za-z]+$/) { m = chain; sub(/^.*\.clock\./, ".clock.", m); calls[++ncalls] = m } }

# `timeout` as a key of the options object of a web-first matcher: a range that statement() drops.
# Not in toEqual({ timeout: 5000 }) or the value given to toHaveJSProperty: that is the expectation.
function timeoutkey(   up, c, u) {
  if (typ[sp] != "{" || K[id[sp]] != "obj" || !(pt == "{" || pt == ",") || typ[sp - 1] != "(") return
  up = id[sp - 1]; c = C[up]
  if (up in helper) { u = un[unitlevel()]; tmo[sp] = ++nuid; addrange(u, "t", nuid); return }
  if (c !~ /(^|\.)expect(\.(soft|poll))?\(\)(\.not)?\.(toBe(Attached|Checked|Disabled|Editable|Empty|Enabled|Focused|Hidden|InViewport|Visible)|toContain(Class|Text)|toHave(Accessible(Description|ErrorMessage|Name)|Attribute|Class|Count|CSS|Id|JSProperty|Role|Screenshot|Text|Title|URL|Value|Values)|toMatchAriaSnapshot|toPass)$/ && c !~ /(^|\.)expect\.poll$/) return
  if (c ~ /toHaveJSProperty$/ && ncm[up] < 2) return
  u = un[unitlevel()]; tmo[sp] = ++nuid; addrange(u, "t", nuid)
}

function word(w, nextc,   dotted) {
  begin(w ~ /^[0-9]/ ? "n" : "w", w)
  dotted = (pt == ".")
  if (dotted) { chain = chain "." w; indef = 0 }
  else {
    # A definition, not a call: function expectTotal(…) {…}, or a method of a class, object or type.
    indef = pt == "function" || (typ[sp] == "{" && ((K[id[sp]] == "class" && pt != "=" && pt != "=>" && pt != "await") || (K[id[sp]] == "obj" && !(id[sp] in rtbody) && (pt == "{" || pt == "," || pt == ";" || pt == "async"))))
    chl = NR; chc = ol + 1                                     # where this chain starts
    if (pt == "as" && lastw == "test") custom[w] = 1            # import { test as scenario }
    chain = (w in custom) ? "test" : w
    # Is this chain a statement of its own, so that nothing awaits or returns its promise?
    loose = fresh || pt == "void"
  }
  if (dotted) { member(); markerref() }
  if (w == "Locator" && pt == ":" && colname != "") nset[colname]++      # never only raw CSS
  if (w == "timeout" && (nextc == ":" || nextc == "," || nextc == "}")) timeoutkey()
  if (!dotted && nextc != ":") {
    if (w == "else") { pend = "if"; pendelse = 1 }
    else if (w == "do") { pend = "loop"; penddo = 1 }
    else if (w == "try") pend = "try"
    else if (w == "catch" && aftertry) { swallow[aftertry] = 1; ctry = aftertry; pend = "catch" }
    else if (w == "finally" && aftertry) { hasfin[aftertry] = 1; ctry = aftertry; pend = "finally" }
    else if (w == "return" || w == "break" || w == "continue") jump(w)
    else if (w == "function") { sfn[sp] = 1; if (typ[sp] == "(" && (id[sp] in cm_l)) hasfn[id[sp]] = 1 }
    else if (w == "class" || w == "interface" || w == "enum" || w == "namespace") scl[sp] = 1
  }
  emit(w)
  if (w == "await" && pt == "for") return     # for await (…)
  if (w != "as") lastw = w
  pt = w; ptk = w ~ /^[0-9]/ ? "n" : "w"
}

# Inside an expect…() helper call the healer may still re-point a locator, whichever argument it is:
# page.getByRole('row').filter({…}).nth(2) is one range, from the start of the chain to its last
# locator method. What follows it (.textContent()) and everything else is compared.
function locatorchain(uid, head,   l, r) {
  for (l = sp - 1; l > 0 && !(id[l] in helper); l--) if (typ[l] == "{" && K[id[l]] != "obj") return
  if (l <= 0) return
  if (head ~ /\(\)\.(getBy[A-Z][A-Za-z]*|locator|frameLocator|contentFrame|first|last|nth|filter|and|or|describe)$/ && (lastcall in lr)) { lr[uid] = lr[lastcall]; return }
  # Arrays have a filter too; a locator's takes an options object.
  if (head !~ /\.(getBy[A-Z][A-Za-z]*|locator|frameLocator|first|last|nth)$/ && !(head ~ /\.filter$/ && substr(line, i + 1) ~ /^[ \t]*\{/)) return
  r = ++nuid; addrange(helper[id[l]], "m", r); S_L[r] = chl; S_C[r] = chc; lr[uid] = r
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
    isexp = (ptk == "w" && (head ~ /expect[A-Za-z0-9_.$]*$/ || (nalso && (pt in alsoexp))))
    # The hook also compares the declaration of an expect…() helper; a list of assertions leaves it out.
    if (mode == "list" && indef) isexp = 0
    if (isexp) {
      u = un[unitlevel()]
      if (!(u in rid)) { rid[u] = id[sp]; rseq[u] = ++seq; order[++nrec] = u }
    }
    if (head ~ /\.(route|routeFromHAR|routeWebSocket)$/) { m = head; sub(/^.*\./, ".", m); calls[++ncalls] = m "(" }
    # const scenario = test.extend({…}): scenario is a test function from here on.
    if (eqname != "" && (head ~ /(^|\.)mergeTests$/ || (head ~ /\.extend$/ && istest(substr(head, 1, length(head) - 7))))) custom[eqname] = 1
    if (head == "") { chl = NR; chc = ol + 1 }
    emit("("); uid = push("(", "call"); C[uid] = head; cs_l[uid] = chl; cs_c[uid] = chc
    # f(…).then(…).catch(…): each call knows the one before it in the chain.
    if (head ~ /\(\)/) before[uid] = lastcall
    if (head ~ /\(\)\.catch$/) for (u = uid; u in before; u = before[u]) swallow[before[u]] = 1
    if (head ~ /\(\)\.then$/) thens[++nthen] = uid
    if (loose && head ~ /(^|\.)(step|all)$/) floating[uid] = 1
    if (isexp) expects[uid] = 1
    S_L[uid] = NR; S_C[uid] = ol + 1
    # Playwright's own expect takes the actual value and a message; a helper also takes the expected one.
    if (isexp && mask && head !~ /(^|\.)expect(\.|$)/ && !indef) { helper[uid] = u; addrange(u, "h", uid) }
    else if (isexp && mask && head !~ /expect\.(not\.)?(any|anything|stringContaining|stringMatching|objectContaining|arrayContaining|arrayOf|closeTo)$/)
      addrange(u, "m", uid)
    if (mask) locatorchain(uid, head)
    if (mode == "lint") lintcall(uid, head)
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
    else {
      chain = C[uid] "()"; mseq[uid] = ++seq; lastcall = uid; chl = cs_l[uid]; chc = cs_c[uid]
      if (uid in lr) { E_L[lr[uid]] = NR; E_C[lr[uid]] = ol + 2 }
    }
  }
  emit(")"); pt = ")"; ptk = "p"
}

function openbrace(   k, uid, u, up, callp) {
  begin("p", "{")
  up = id[sp]; callp = 0; k = ""; istype = 0
  if (pend != "") { k = pend; pend = ""; pendelse = 0 }
  # function f(): { path: string } {…}: the first brace is the return type.
  else if (sfn[sp] && (pt == ":" || pt == "<" || pt == "|" || pt == "&" || pt == ",")) istype = 1
  else if (pt == "=>" || sfn[sp]) { k = "fn"; if (typ[sp] == "(" && K[up] == "call") callp = up }
  else if (scl[sp]) k = "class"
  else if (sp && K[up] == "class" && pt != "=" && pt != ":") k = "fn"
  else if (sp && K[up] == "obj" && pt == ")") k = "fn"
  else if (typ[sp] == "{" && K[up] == "switch" && pt == ":") k = "block"
  else if (pt == ")" || (isunit(sp) && typ[sp] != "[" && (pt == "" || pt == ";" || pt == "{" || pt == "}"))) k = "block"
  else k = "obj"
  if (istype) k = "obj"
  gen = (k == "fn" && sgen[sp])
  u = un[unitlevel()]
  emit("{")
  isstmt = sfn[sp] && typ[sp] != "("
  if (!istype) { sfn[sp] = 0; sgen[sp] = 0 }
  uid = push("{", k)
  if (k == "obj" && (pt == ">" || pt == "void")) rtbody[uid] = 1        # { m(): Promise<void> {…} }: a body, not an object
  if (gen) isgen[uid] = 1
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
  endtimeout()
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
    begin("p", "["); if (chain == "" && pt != "]") { chl = NR; chc = ol + 1 }
    emit("["); uid0 = push("[", "arr"); idx[uid0] = chain; cs_l[uid0] = chl; cs_c[uid0] = chc
    pt = "["; ptk = "p"; chain = ""; return
  }
  if (c == "]") {
    nl = 0
    while (typ[sp] == "1") { boundary(sp); pop() }
    chain = ""
    if (typ[sp] == "[") {
      boundary(sp); uid0 = id[sp]; pop(); emit("]"); chl = cs_l[uid0]; chc = cs_c[uid0]
      # test['skip'](…) is test.skip(…)
      if (ptk == "s" && brlit != "" && idx[uid0] != "") { chain = idx[uid0] "." brlit; member(); markerref(); pt = brlit; ptk = "w"; return }
    } else emit("]")
    pt = "]"; ptk = "p"; return
  }
  if (c == ";") {
    nl = 0; pend = ""; pendelse = 0
    endstmt(); eqname = ""; emit(";"); pt = ";"; ptk = "p"; chain = ""; return
  }
  if (c == ",") {
    nl = 0
    if (typ[sp] == "(") ncm[id[sp]]++
    endtimeout()
    if (typ[sp] == "[") boundary(sp)
    else if (typ[sp] == "(" && !(id[sp] in cm_l)) { cm_l[id[sp]] = NR; cm_c[id[sp]] = ol + 1 }
    emit(","); pt = ","; ptk = "p"; chain = ""; return
  }
  begin("p", c); emit(c)
  if (c == "*" && pt == "function") { sgen[sp] = 1; return }
  if (c == ":") colname = (ptk == "w") ? pt : (ptk == "s") ? laststr : ""
  # const TOTAL: string = … names TOTAL, not string.
  if (c == "=") { eqname = (ptk != "w") ? "" : (pt == "string" && colname != "") ? colname : pt; if (eqname != "") nset[eqname]++ }
  pt = c; ptk = "p"
  if (c != ".") chain = ""
}

# --- mode=lint --------------------------------------------------------------------------
# `// reviewer-skip-check-9: bugs/<slug>.md` (agents/reviewer.md, "Escape hatch"). It covers the
# statement it stands on, or the one right below when the comment has the line to itself.
function waiver(t,   n, p) {
  if (mode != "lint") return
  while (match(t, /reviewer-skip-check-[0-9]+:[ \t]*bugs\/[A-Za-z0-9_.\/-]+\.md/)) {
    n = substr(t, RSTART + 20, RLENGTH - 20); t = substr(t, RSTART + RLENGTH)
    p = n; sub(/:.*$/, "", n); sub(/^[0-9]+:[ \t]*/, "", p)
    if (p !~ /\.\./) W[n, NR] = p
  }
}
function carrywaiver(code, src,   k, n) {
  for (k = 1; k <= 4; k++) {
    n = lintcheck[k]
    if (code !~ /[^ \t]/) {
      if ((n, NR) in W) above[n] = W[n, NR]
      else if (src !~ /[^ \t]/) above[n] = ""
    } else { if (above[n] != "" && !((n, NR) in W)) W[n, NR] = above[n]; above[n] = "" }
  }
}
function flag(check, key, l, u) { nv++; v_c[nv] = check; v_k[nv] = quoted(key); v_l[nv] = l; v_u[nv] = u }
# Elements no getBy… factory can reach, named by tag alone or with its own attributes.
function bareelement(s) { return s ~ /^(iframe|canvas|meta)([.#][A-Za-z0-9_-]+|\[[^]]*\])*$/ }
# Calls whose string is text to show or to compare, not an instruction to Playwright.
function takestext(c) { return istest(c) || isdesc(c) || c ~ /(^|\.)(step|getBy[A-Z][A-Za-z]*|to[A-Z][A-Za-z]*)$/ }
function lintstring(s,   l, c, u) {
  u = un[unitlevel()]
  for (l = sp; l > 0 && typ[l] == "{" && K[id[l]] == "obj"; l--) ;
  c = typ[l] == "(" ? C[id[l]] : ""
  if (typ[sp] == "(" && c ~ /\.locator$/ && !ncm[id[sp]]) { if (!bareelement(s)) flag(9, ".locator(" s ")", NR, u) }
  else if (s ~ /^(.*>>[ \t]*)?xpath=/ && !takestext(c)) flag(9, s, NR, u)
  if (s == "networkidle" && ((pt == ":" && lastw == "waitUntil") || !takestext(c))) flag(5, s, NR, u)
  if (pt == "=" && eqname != "") named(eqname, s)
  else if (pt == ":" && colname != "" && typ[sp] == "{" && K[id[sp]] == "obj") { nset[colname]++; named(colname, s) }
}
# const ROW = '.row', { row: '.row' }, static ROW = '.row': a name that only ever holds raw CSS, so
# .locator(ROW) and .locator(this.sel.row) are raw CSS too. A name that also holds something else
# (a Locator, a text) is left to the reviewer: this does not follow scopes.
function named(name, s,   w, n, j, css) {
  css = s ~ /[.#][A-Za-z_-]|\[[^]]*\]|>|:[a-z]|\/\/|^xpath=/
  if (!css) {
    n = split(s, w, " "); css = n > 0
    for (j = 1; j <= n; j++) if (!(w[j] in htmltag)) css = 0
  }
  if (css && !bareelement(s)) ncss[name]++
}
function lintcall(uid, head) {
  if (head ~ /\.(waitForTimeout|routeFromHAR|locator)$/ || head ~ /(^|\.)page\.\$\$?$/ || (head ~ /\.only$/ && (istest(head) || isdesc(head))) || head ~ /(^|\.)expect\(\)(\.not)?\.(toBe|toEqual|toStrictEqual)[A-Za-z]*$/) {
    lcall[++nlc] = uid; l_u[nlc] = un[unitlevel()]
  }
}
# One line per banned construct: <reviewer check> <what it is> <bugs/ file of its waiver|-> <line>.
# The second field leaves out the code around it, so spec-lint.sh can tell an old one from a new one.
function lint(   k, m, c, a, w, u) {
  for (k = 1; k <= nlc; k++) {
    m = lcall[k]; c = C[m]; u = l_u[k]; sub(/^.*\./, "", c)
    a = (m in E_L) ? trim(text(S_L[m], S_C[m], E_L[m], E_C[m])) : ""
    if (c == "waitForTimeout") flag(5, c "(" a ")", S_L[m], u)
    else if (c == "routeFromHAR") flag(11, c "(" a ")", S_L[m], u)
    else if (c == "only") flag(11, C[m], S_L[m], u)
    else if (c ~ /^\$/) flag(9, "page." c "(" a ")", S_L[m], u)
    else if (c == "locator") {
      if (m in cm_l) a = trim(text(S_L[m], S_C[m], cm_l[m], cm_c[m]))
      sub(/ as (string|const)$/, "", a); sub(/!$/, "", a)
      if (a ~ /^[A-Za-z0-9_$.]+$/) {
        sub(/^.*\./, "", a)
        if (ncss[a] && ncss[a] == nset[a]) flag(9, ".locator(" a ")", S_L[m], u)
      }
    } else if ((m in before) && (before[m] in E_L)) {
      w = before[m]; w = trim(text(S_L[w], S_C[w], E_L[w], E_C[w]))
      if (w ~ /^(true|false|-?[0-9]+)$/) flag(1, "expect(" w ")." c "(" a ")", S_L[m], u)
    }
  }
  for (k = 1; k <= nv; k++) {
    c = v_c[k]; u = v_u[k]; w = "-"
    if ((c, v_l[k]) in W) w = W[c, v_l[k]]
    else if ((c, u_sl[u]) in W) w = W[c, u_sl[u]]
    else if ((c, u_tl[u]) in W) w = W[c, u_tl[u]]
    print c "\t" v_k[k] "\t" w "\t" trim(L[v_l[k]])
  }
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
  n = split("a article aside button details dialog div footer form h1 h2 h3 h4 h5 h6 header img input label li main nav ol option p section select span summary svg table tbody td textarea tfoot th thead tr ul", ws, " ")
  for (i = 1; i <= n; i++) htmltag[ws[i]] = 1
  nalso = split(also, ws, " "); for (i = 1; i <= nalso; i++) alsoexp[ws[i]] = 1
  if (mode == "list") { mask = 1; ctx = 1 }
  split("1 5 9 11", lintcheck, " ")                         # the reviewer checks spec-lint.sh denies on
  SQ = sprintf("%c", 39); BT = sprintf("%c", 96); DQ = "\""
  sp = 0; id[0] = 0; typ[0] = "{"; K[0] = "base"; ust[0] = 0; st = 0; pt = ""; ptk = "p"; pend = ""
}

{
  line = $0; sub(/\r$/, "", line)
  n = length(line); i = 1; out = ""; ol = 0; nl = 1
  while (i <= n) {
    c = substr(line, i, 1)
    if (st == 4) {                                   # block comment
      if (i == 1) waiver(line)
      p = index(substr(line, i), "*/")
      if (!p) break
      i += p + 1; st = 0; emit(" "); continue
    }
    if (st == 3) {                                   # template literal text
      if (c == "\\") { emit(quoted(substr(line, i, 2))); i += 2; continue }
      if (c == BT) { pop(); emit(c); i++; st = 0; pt = "str"; ptk = "s"; brlit = ""; chain = ""; continue }
      if (c == "$" && substr(line, i + 1, 1) == "{") { emit("${"); push("$", "tpl"); st = 0; pt = "("; ptk = "p"; i += 2; continue }
      emit(quoted(c)); i++; continue
    }
    if (c == " " || c == "\t") { emit(c); i++; continue }
    d = substr(line, i, 2)
    if (d == "//") { waiver(substr(line, i)); break }
    if (d == "/*") { waiver(substr(line, i)); st = 4; i += 2; continue }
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
      if (j > n) j = n
      # { 'timeout': 5000 } is the same option as { timeout: 5000 }.
      begin("s", c)
      if (substr(line, i + 1, j - i - 1) == "timeout" && substr(line, j + 1) ~ /^[ \t]*:/) timeoutkey()
      if (mode == "lint") { laststr = substr(line, i + 1, j - i - 1); lintstring(laststr) }
      brlit = (pt == "[") ? substr(line, i + 1, j - i - 1) : ""
      emit(quoted(substr(line, i, j - i + 1))); i = j + 1; pt = "str"; ptk = "s"; continue
    }
    if (c == BT) {
      begin("p", c)
      if (mode == "lint") { rest = substr(line, i + 1); p = index(rest, BT); lintstring(p ? substr(rest, 1, p - 1) : rest) }
      emit(c); push(BT, "tpl"); st = 3; i++; continue
    }
    if (c == "/" && regexok()) {
      p = regexlen(substr(line, i))
      if (p) { begin("s", c); emit(quoted(substr(line, i, p))); i += p; pt = "re"; ptk = "s"; chain = ""; continue }
    }
    if (d == "=>") { if (typ[sp] == "(" && (id[sp] in cm_l)) hasfn[id[sp]] = 1; begin("p", d); emit(d); i += 2; pt = d; ptk = "p"; chain = ""; continue }
    if (d == "?." && substr(line, i + 2, 1) !~ /[0-9]/) { emit(d); i += 2; nl = 0; if (substr(line, i, 1) != "(") { pt = "."; ptk = "p" } continue }
    if (substr(line, i, 3) == "...") { begin("p", ","); emit("..."); i += 3; pt = ","; ptk = "p"; chain = ""; continue }
    punct(c); i++
  }
  if (st == 3) out = out "\007"                      # a line break inside a template is part of it
  L[NR] = out
  if (mode == "lint") carrywaiver(out, line)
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
# Nothing but literals: no name is left once strings, numbers, keys and type words are taken out.
function isliteral(s) {
  gsub(/\\./, "", s)
  gsub(/'[^']*'|"[^"]*"|`[^`$]*`/, "0", s)
  gsub(/[A-Za-z_$][A-Za-z0-9_$]*[ ]*:/, "", s)
  gsub(/0[xXoObB][0-9a-fA-F_]+n?|[0-9][0-9_.]*([eE][-+]?[0-9]+)?n?/, "", s)
  s = " " s " "; gsub(/[^A-Za-z0-9_$]/, "  ", s)
  gsub(/ (true|false|null|undefined|NaN|Infinity|as|satisfies|const|string|number|boolean|any|unknown|never|void|typeof|new|String|Number|Boolean) /, " ", s)
  return s !~ /[A-Za-z_$]/
}
# How many constants does the callback of expect.poll(…) return?
function constreturns(uid,   f, k, n, r, t) {
  n = 0
  for (f = uid + 1; f <= nuid; f++) if (K[f] == "fn" && FP[f] == uid) {
    for (k = 1; k <= nret[f]; k++) {
      r = ret_u[f, k]; t = trim(text(u_sl[r], u_sc[r], u_el[r], u_ec[r]))
      if (sub(/^.*return /, "", t) && isliteral(t)) n++
    }
    return n
  }
  t = trim(text(S_L[uid], S_C[uid], E_L[uid], E_C[uid]))
  if (uid in cm_l) t = trim(text(S_L[uid], S_C[uid], cm_l[uid], cm_c[uid]))
  return sub(/^(async )?\([^)]*\) ?=> ?/, "", t) && isliteral(t)
}

function isbefore(l1, c1, l2, c2) { return l1 < l2 || (l1 == l2 && c1 < c2) }
# The names a spec imports from its oracle module: import { TOTAL } from './cart.oracle'.
function oraclenames(   u, t, n, w, j) {
  for (u = 1; u <= nun; u++) if (!u_in[u] && substr(L[u_sl[u]], u_sc[u], 6) == "import") {
    t = trim(text(u_sl[u], u_sc[u], u_el[u], u_ec[u]))
    if (!sub(/from ?['"][^'"]*oracle(\.[a-z]+)?['"].*$/, "", t)) continue
    n = split(t, w, /[^A-Za-z0-9_$]+/)
    for (j = 2; j <= n; j++) if (w[j] != "" && w[j] != "type" && w[j] != "as") oname[w[j]] = 1
  }
}
# The first argument of an expect…() helper, its locators already `#`. Usually it is the locator, also
# when it is only a name (checkout.total), so it is masked. But checkout.expectTotal(154) takes the
# expected value there, so what cannot be a locator is kept and compared: a literal, a template, an
# object, arithmetic, a name from the oracle module and, when no other argument could hold the
# expected value, one that calls itself expected…. What a call is given does not count, so
# cart.rowFor(SEAT.label) is a locator; only a conversion (String(TOTAL)) is looked into.
function firstarg(a, alone,   t, n, w, j) {
  a = trim(a); t = a; gsub(/[{} \002,]/, "", t)
  if (t == "" || t == "#") return "#"
  if (a ~ /^[-'"`\/{0-9]/) return a
  t = a; gsub(/\\./, "", t); gsub(/'[^']*'|"[^"]*"|`[^`$]*`/, "0", t); gsub(/#/, "loc", t)
  if (isliteral(t)) return a
  while (match(t, /(^|[^A-Za-z0-9_$.])(String|Number|parseInt|parseFloat|Math\.[a-z]+|JSON\.stringify|format[A-Za-z]*)\(/))
    t = substr(t, 1, RSTART + RLENGTH - 2) " " substr(t, RSTART + RLENGTH)
  while (gsub(/\([^()]*\)/, "", t)) ;
  while (gsub(/[A-Za-z0-9_$]\[[^][]*\]/, "x", t)) ;
  n = split(t, w, /[^A-Za-z0-9_$]+/)
  for (j = 1; j <= n; j++) if ((w[j] in oname) || w[j] ~ /^([oO]racle|ORACLE)/ || (alone && w[j] ~ /^(expected|EXPECTED)/)) return a
  return t ~ /[-+*\/%]/ ? a : "#"
}
# The text of unit u from (l, c) to (zl, zc) with its ranges, from the k-th on, replaced.
function render(u, k, l, c, zl, zc,   uid, s, el, ec, a, rest) {
  s = ""
  for (; k <= nr[u]; k++) {
    uid = r_u[u, k]
    if (isbefore(S_L[uid], S_C[uid], l, c)) continue                       # inside a range already cut
    if (!isbefore(S_L[uid], S_C[uid], zl, zc)) continue
    s = s text(l, c, S_L[uid], S_C[uid])
    if (uid in E_L) { el = E_L[uid]; ec = E_C[uid] } else { el = u_el[u]; ec = u_ec[u] }
    if (r_k[u, k] == "b") s = s "~"                     # a nested { block }: its assertions have records of their own
    else if (r_k[u, k] == "t") s = s "\002"
    else if (r_k[u, k] == "h") {
      rest = ""
      if (uid in cm_l) {
        rest = render(u, k + 1, cm_l[uid], cm_c[uid], el, ec); gsub(/[{} \t\002,]/, "", rest)
        el = cm_l[uid]; ec = cm_c[uid]
      }
      a = firstarg(render(u, k + 1, S_L[uid], S_C[uid], el, ec), rest == "")
      # expectEventually(async () => { return '5'; }, '5') can never fail, like expect.poll below.
      if (a == "#" && text(S_L[uid], S_C[uid], el, ec) ~ /=>|function/ && (rest = constreturns(uid))) a = a "returns " rest " literal"
      s = s a
    } else {
      # expect('A').toHaveText('A') can never fail: a literal argument is not a re-pointed locator.
      a = (uid in E_L) ? trim(text(S_L[uid], S_C[uid], el, ec)) : ""
      s = s ((uid in E_L) && C[uid] ~ /(^|\.)expect(\.(soft|poll))?$/ && isliteral(a) ? "#literal" : "#")
      if (C[uid] ~ /expect\.poll$/ && (a = constreturns(uid))) s = s "returns " a " literal"
    }
    l = el; c = ec
  }
  return s text(l, c, zl, zc)
}

function statement(u,   s) {
  s = render(u, 1, u_sl[u], u_sc[u], u_el[u], u_ec[u])
  # A dropped `timeout` option leaves nothing behind: not a comma, not an empty { }.
  gsub(/\002[ \t]*,[ \t]*/, "\002", s); gsub(/,[ \t]*\002/, "\002", s)
  gsub(/,[ \t]*\{[ \t]*\002[ \t]*\}/, "", s); gsub(/\([ \t]*\{[ \t]*\002[ \t]*\}[ \t]*,?[ \t]*\)/, "()", s)
  gsub(/\002/, "", s)
  s = trim(s)
  # What Prettier adds or removes when it re-wraps a line.
  gsub(/\( /, "(", s); gsub(/ \)/, ")", s); gsub(/\{ /, "{", s); gsub(/ \}/, "}", s)
  gsub(/\[ /, "[", s); gsub(/ \]/, "]", s); gsub(/, ?\}/, "}", s); gsub(/, ?\]/, "]", s)
  gsub(/, ?\)/, ")", s); gsub(/\) \./, ").", s)
  return s
}

# Is this function run by whoever it is handed to?
function runs(f,   c, p) {
  c = FC[f]
  if (f in isgen) return 0                              # the runner gets a generator object back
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
    # The one marker an agent may add by itself: the verifier's, on a test whose oracle proves
    # nothing. Parking a RED test is a human's decision, so the healer has none.
    ok = agent == "verifier" && body && b ~ /^['"`]bugs\// && op == "fixme" && a == "true"
    if (ok) continue
    sk_s[f, ++nsk[f]] = body ? mseq[m] : 0
    sk_a[f, nsk[f]] = (a == "" || a ~ /^(true|!0|[1-9][0-9]*)$/ || a ~ /^['"`]/)
  }
}

# What test(…) or describe(…) is given before its function: the title and the { tag: … } details.
function headof(t,   f) {
  for (f = t + 1; f <= nuid; f++) if (K[f] == "fn" && FP[f] == t) return text(S_L[t], S_C[t], S_L[f], S_C[f])
  return (t in E_L) ? text(S_L[t], S_C[t], E_L[t], E_C[t]) : ""
}
# Does `--grep @smoke` select this test? The tag may be on it or on a describe around it. A tag that
# is computed ({ tag: c.tags }) cannot be read, so the answer is "maybe": the value may come from
# another file. 2 = yes, 1 = maybe, 0 = no.
function insmoke(t,   h, may) {
  may = 0
  for (; t; t = par[t]) if (K[t] == "call" && (istest(C[t]) || isdesc(C[t]))) {
    h = headof(t)
    if (h ~ /@smoke/) return 2
    if (sub(/^.*[^A-Za-z0-9_$]tag['"]?[ \t]*:[ \t]*/, "", h)) {
      gsub(/'[^']*'|"[^"]*"/, "", h)
      if (h ~ /^(\[[^\]]*)?[A-Za-z_$`]/) may = 1
    }
  }
  return may
}
# One line per marker that keeps a test from failing the run: <smoke: 0|1|2> <line> <marker> <bug|-> <title>.
# test.skip counts only when it is unconditional or names a bug: test.skip(!BASE_URL, '…') is a guard.
function parked(   k, m, a, op, all, decl, scope, u, t, j, smoke) {
  for (k = 1; k <= nmk; k++) {
    m = mk[k]
    if (!(m in E_L)) continue
    all = trim(text(S_L[m], S_C[m], E_L[m], E_C[m]))
    a = (m in cm_l) ? trim(text(S_L[m], S_C[m], cm_l[m], cm_c[m])) : all
    op = C[m]; sub(/\.only$/, "", op); sub(/^.*\./, "", op)
    decl = isdesc(C[m]) || (a ~ /^['"`]/ && (m in hasfn))
    if (a == "false") continue
    if (op == "skip" && !decl && a != "" && !isliteral(a) && all !~ /['"`]bugs\//) continue
    scope = 0
    if (decl && (istest(C[m]) || isdesc(C[m]))) scope = m
    else for (u = par[m]; u; u = par[u]) if (K[u] == "call" && (istest(C[u]) || isdesc(C[u]))) { scope = u; break }
    smoke = insmoke(scope)
    if (!scope || isdesc(C[scope])) for (j = 1; j <= nt && smoke < 2; j++) {
      for (u = tests[j]; u && u != scope; u = par[u]) ;
      if (u == scope && !ismarkercall(tests[j]) && (t = insmoke(tests[j])) > smoke) smoke = t
    }
    t = ""
    for (u = scope; u; u = par[u]) if (K[u] == "call" && (istest(C[u]) || isdesc(C[u])) && (u in cm_l))
      t = trim(text(S_L[u], S_C[u], cm_l[u], cm_c[u])) (t == "" ? "" : " > " t)
    if (t == "") t = "every test in the file"
    a = "-"
    if (match(decl ? headof(m) : all, /bugs\/[A-Za-z0-9_.\/-]+\.md/)) a = substr(decl ? headof(m) : all, RSTART, RLENGTH)
    gsub(/[\005\007]/, " ", t)
    print smoke "\t" S_L[m] "\ttest." op "\t" a "\t" t
  }
}
# test.fail(cond, …) in a body has the shape of a test call but declares none.
function ismarkercall(t) { return ismarker(C[t]) && !(t in hasfn) }

# A call that puts a step-8b probe in place, or takes one away.
function isprobe(c) { return c ~ /\.(route|unroute|routeWebSocket|evaluate|evaluateAll|addInitScript)$/ }
# The verifier may not touch any part of an expect, and the body of expect(async () => {…}).toPass()
# or expect.poll(…) is part of it. Its statements get a record each, the probe's own excepted.
function incallback(u,   a, hit) {
  if (u in rid) return 0
  hit = 0
  for (a = u_in[u]; a; a = par[a]) {
    if (K[a] != "call") continue
    if (isprobe(C[a])) return 0
    if (a in expects) hit = 1
  }
  return hit
}

# mode=list. One line per test:       T <n> <line> <last line> <title>
# and one per assertion, in order:   A <n, or 0 outside every test> <line> <cond,swallow,uncalled,exit,skip,always,loop> <statement> <source>
# <cond> leaves out the loops here: for (const c of CASES) is how a table of cases runs.
# <statement> is what the records above compare, <source> the code it was made from.
function listtest(t) { print "T\t" number[t] "\t" S_L[t] "\t" ((t in E_L) ? E_L[t] : NR) "\t" title[t] }
function list(k, u, s, counts) {
  print "A\t" r_n[k] + 0 "\t" u_sl[u] "\t" counts "\t" s "\t" trim(text(u_sl[u], u_sc[u], u_el[u], u_ec[u]))
}

function put(s, kind, n, k) {
  if (kind != "" && !n) return
  print s "\t\t" kind "\t" n
  if (r_n[k]) { print s "\t#" r_n[k] "\t" kind "\t" n; print s "\t=" r_t[k] "\t" kind "\t" n }
}

END {
  ol = length(L[NR])
  for (l = sp; l >= 0; l--) if (isunit(l) && ust[l]) { u_el[un[l]] = NR; u_ec[un[l]] = ol + 1; u_tl[un[l]] = tl }
  if (mode == "clean") { for (l = 1; l <= NR; l++) print L[l]; exit }
  if (mode == "parked") { parked(); exit }
  if (mode == "lint") { lint(); exit }
  if (mode == "calls") { for (k = 1; k <= ncalls; k++) print calls[k]; exit }

  for (k = 1; k <= nthen; k++) if (thens[k] in cm_l)    # .then(ok, onRejected)
    for (u = thens[k]; u in before; u = before[u]) swallow[before[u]] = 1
  if (!mask) for (u = 1; u <= nun; u++) if (incallback(u)) {
    t = trim(text(u_sl[u], u_sc[u], u_el[u], u_ec[u]))
    if (t == "" || t ~ /^(await )?[A-Za-z_$.()]+\.(route|unroute|routeWebSocket|evaluate|evaluateAll|addInitScript)\(/) continue
    rid[u] = u_in[u]; rseq[u] = 0; order[++nrec] = u
  }
  if (mask) oraclenames()
  if (ctx) {
    readmarkers()
    nt2 = 0
    for (k = 1; k <= nt; k++) {
      t = tests[k]
      if (!(t in cm_l)) continue                       # test() with one argument declares nothing
      a = trim(text(S_L[t], S_C[t], cm_l[t], cm_c[t]))
      for (u = par[t]; u; u = par[u]) if (K[u] == "call" && isdesc(C[u]) && (u in cm_l))
        a = trim(text(S_L[u], S_C[u], cm_l[u], cm_c[u])) " > " a
      title[t] = a; number[t] = ++nt2
      if (mode == "list") { if (!ismarkercall(t)) listtest(t); continue }
      print "\t=" a "\ttitle\t0"
    }
    if (mode != "list") print "\t\tcount\t" nt2
  }
  for (k = 1; k <= nrec; k++) {
    u = order[k]; s = statement(u)
    if (s == "") continue
    if (!ctx) { put(s, "", 0, k); continue }
    cond = lop = swal = unc = ex = skp = alw = 0
    a = rid[u]
    while (1) {
      if (a) {
        kd = K[a]
        if (kd == "loop") lop++
        if (kd == "if" || kd == "loop" || kd == "switch" || kd == "catch") cond++
        else if (kd == "try" && ((a in swallow) || !(a in hasfin))) swal++   # no catch and no finally: half an edit
        else if (kd == "fn" && !runs(a)) unc++
        else if (kd == "call") {
          if ((a in swallow) || (a in floating) || C[a] ~ /(^|\.)(allSettled|race|any)$/) swal++
          if (C[a] ~ /\.(skip|fixme|fail)$/) { skp++; alw++ }
          if (!r_n[k] && (a in title)) { r_t[k] = title[a]; r_n[k] = number[a] }
        }
      }
      for (j = 1; j <= nev[a]; j++) if (ev_s[a, j] < rseq[u]) ex++
      for (j = 1; j <= nsk[a]; j++) if (sk_s[a, j] < rseq[u]) { skp++; alw += sk_a[a, j] }
      if (!a) break
      a = par[a]
    }
    if (mode == "list") { list(k, u, s, cond - lop "," swal "," unc "," ex "," skp "," alw "," lop); continue }
    put(s, "", 0, k); put(s, "cond", cond, k); put(s, "swallow", swal, k); put(s, "uncalled", unc, k)
    put(s, "exit", ex, k); put(s, "skip", skp, k); put(s, "always", alw, k)
  }
}
