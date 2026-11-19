"""Analyse structurelle légère du SystemVerilog du profil SV-synth, pour check_style.py (SF-HDL-001 §7, §8).

Découpe le texte en jetons, puis analyse les blocs always_ff / always_comb en arbre d'instructions
(begin/end, if/else, case, for, affectations). Fournit aussi les types enum, les ports et les
connexions d'instances. Ce n'est pas un analyseur complet de SystemVerilog : il suppose du code
proche de la norme, et tout ce qu'il ne reconnaît pas est traité comme une instruction simple.
"""

import re
from dataclasses import dataclass, field

KEYWORDS = {
    "module", "endmodule", "begin", "end", "if", "else", "case", "casez", "casex", "endcase", "unique",
    "unique0", "priority", "always_ff", "always_comb", "always_latch", "always", "assign", "for", "while",
    "generate", "endgenerate", "function", "endfunction", "task", "endtask", "return", "typedef", "enum",
    "struct", "packed", "package", "endpackage", "import", "input", "output", "inout", "logic", "wire",
    "reg", "bit", "int", "integer", "unsigned", "signed", "localparam", "parameter", "default", "initial",
    "genvar", "posedge", "negedge", "or", "and", "not", "automatic", "void", "string", "byte",
}

TOKEN_RE = re.compile(
    r"(?P<num>\d*'[sS]?[bBoOdDhH][0-9a-fA-F_xXzZ?]+|'[01xzXZ]\b|\d[\d_]*(?:\.\d+)?)"
    r"|(?P<id>[A-Za-z_][A-Za-z0-9_$]*)"
    r"|(?P<sys>\$[A-Za-z_]\w*)"
    r"|(?P<op>===|!==|<<<|>>>|<=|>=|==|!=|&&|\|\||<<|>>|\*\*|->|::|\+:|-:|'\{|'\(|[^\s])"
)


@dataclass
class Tok:
    text: str
    line: int
    kind: str  # num | id | sys | op


def tokenize(lines):
    """Jetons du code (commentaires, chaînes et directives `… retirés), avec leur numéro de ligne."""
    text = "\n".join(lines)
    text = re.sub(r"/\*.*?\*/", lambda m: "\n" * m.group().count("\n"), text, flags=re.S)
    toks = []
    for n, line in enumerate(text.split("\n"), 1):
        code = line.split("//", 1)[0]
        code = re.sub(r'"(?:\\.|[^"\\])*"', '""', code)
        if code.lstrip().startswith("`"):
            continue
        for m in TOKEN_RE.finditer(code):
            toks.append(Tok(m.group(), n, m.lastgroup))
    return toks


# ---------------------------------------------------------------------- arbre d'instructions
@dataclass
class Node:
    line: int


@dataclass
class Block(Node):
    label: str = ""
    end_label: str = ""
    end_line: int = 0
    stmts: list = field(default_factory=list)


@dataclass
class If(Node):
    then: Node = None
    els: Node = None
    reads: set = field(default_factory=set)


@dataclass
class CaseItem:
    line: int
    labels: list
    is_default: bool
    stmt: Node


@dataclass
class Case(Node):
    expr: str = ""
    items: list = field(default_factory=list)
    end_line: int = 0
    reads: set = field(default_factory=set)


@dataclass
class For(Node):
    body: Node = None


@dataclass
class Assign(Node):
    lhs: set = field(default_factory=set)
    reads: set = field(default_factory=set)
    op: str = "="


@dataclass
class Other(Node):
    reads: set = field(default_factory=set)


@dataclass
class Always(Node):
    kind: str = ""  # always_ff | always_comb | always_latch | always
    body: Node = None


class Parser:
    def __init__(self, toks):
        self.t = toks
        self.n = len(toks)

    def tx(self, i):
        return self.t[i].text if i < self.n else ""

    def idents(self, a, b):
        """Identifiants lus entre les jetons a et b (hors membres .x, appels f(), mots-clés, $système)."""
        out = set()
        for k in range(a, b):
            tk = self.t[k]
            if tk.kind != "id" or tk.text in KEYWORDS:
                continue
            if k > 0 and self.t[k - 1].text in (".", "::"):
                continue
            if k + 1 < self.n and self.t[k + 1].text in ("(", "'(", "::"):
                continue
            out.add(tk.text)
        return out

    def skip_group(self, i):
        """i sur ( [ ou { : index après la fermeture correspondante."""
        pairs = {"(": ")", "[": "]", "{": "}", "'(": ")", "'{": "}"}
        depth = 0
        while i < self.n:
            x = self.tx(i)
            if x in pairs:
                depth += 1
            elif x in (")", "]", "}"):
                depth -= 1
                if depth == 0:
                    return i + 1
            i += 1
        return i

    def label_after(self, i):
        """Étiquette « : nom » en position i : (nom, index suivant), ou ("", i)."""
        if self.tx(i) == ":" and i + 1 < self.n and self.t[i + 1].kind == "id":
            return self.t[i + 1].text, i + 2
        return "", i

    def stmt(self, i):
        x = self.tx(i)
        line = self.t[i].line if i < self.n else 0
        if x in ("unique", "unique0", "priority"):
            return self.stmt(i + 1)
        if x == "begin":
            label, i = self.label_after(i + 1)
            blk = Block(line, label=label)
            while i < self.n and self.tx(i) != "end":
                node, i = self.stmt(i)
                if node is not None:
                    blk.stmts.append(node)
            blk.end_line = self.t[i].line if i < self.n else line
            blk.end_label, i = self.label_after(i + 1)
            return blk, i
        if x == "if":
            j = self.skip_group(i + 1)
            node = If(line, reads=self.idents(i + 1, j))
            node.then, j = self.stmt(j)
            if self.tx(j) == "else":
                node.els, j = self.stmt(j + 1)
            return node, j
        if x in ("case", "casez", "casex"):
            j = self.skip_group(i + 1)
            node = Case(line, expr=" ".join(t.text for t in self.t[i + 2:j - 1]), reads=self.idents(i + 1, j))
            while j < self.n and self.tx(j) != "endcase":
                il = self.t[j].line
                if self.tx(j) == "default":
                    j += 1
                    if self.tx(j) == ":":
                        j += 1
                    st, j = self.stmt(j)
                    node.items.append(CaseItem(il, ["default"], True, st))
                    continue
                k, depth = j, 0
                while k < self.n:
                    y = self.tx(k)
                    if y in ("(", "[", "{", "'(", "'{"):
                        depth += 1
                    elif y in (")", "]", "}"):
                        depth -= 1
                    elif y == ":" and depth == 0:
                        break
                    k += 1
                labels = [t.text for t in self.t[j:k] if t.kind == "id"]
                st, j = self.stmt(k + 1)
                node.items.append(CaseItem(il, labels, False, st))
            node.end_line = self.t[j].line if j < self.n else line
            return node, j + 1
        if x in ("for", "while"):
            j = self.skip_group(i + 1)
            body, j = self.stmt(j)
            return For(line, body=body), j
        if x == ";":
            return None, i + 1
        # instruction simple jusqu'au ; de même niveau
        j, depth, op_at = i, 0, None
        while j < self.n:
            y = self.tx(j)
            if y in ("(", "[", "{", "'(", "'{"):
                depth += 1
            elif y in (")", "]", "}"):
                depth -= 1
            elif depth == 0 and y in ("=", "<=") and op_at is None:
                op_at = j
            elif depth == 0 and y == ";":
                break
            if y in ("end", "endcase", "endmodule") and depth == 0:
                break
            j += 1
        if op_at is None:
            return Other(line, reads=self.idents(i, j)), j + 1
        lhs, depth = set(), 0
        for k in range(i, op_at):
            y = self.tx(k)
            if y == "[":
                depth += 1
            elif y == "]":
                depth -= 1
            elif depth == 0 and self.t[k].kind == "id" and y not in KEYWORDS and not (k > i and self.tx(k - 1) == "."):
                lhs.add(y)
        reads = self.idents(op_at + 1, j) | (self.idents(i, op_at) - lhs)
        return Assign(line, lhs=lhs, reads=reads, op=self.tx(op_at)), j + 1

    def always_blocks(self):
        out, i = [], 0
        while i < self.n:
            x = self.tx(i)
            if x in ("always_ff", "always_comb", "always_latch", "always"):
                line = self.t[i].line
                j = i + 1
                if self.tx(j) == "@":
                    j = self.skip_group(j + 1) if self.tx(j + 1) == "(" else j + 2
                body, j = self.stmt(j)
                out.append(Always(line, kind=x, body=body))
                i = j
            else:
                i += 1
        return out


# ---------------------------------------------------------------------- parcours
def walk(node):
    """Tous les nœuds de l'arbre (préfixe)."""
    if node is None:
        return
    yield node
    if isinstance(node, Block):
        for s in node.stmts:
            yield from walk(s)
    elif isinstance(node, If):
        yield from walk(node.then)
        yield from walk(node.els)
    elif isinstance(node, Case):
        for it in node.items:
            yield from walk(it.stmt)
    elif isinstance(node, For):
        yield from walk(node.body)


def assigned(node):
    """Signaux affectés quelque part dans le nœud."""
    out = set()
    for n in walk(node):
        if isinstance(n, Assign):
            out |= n.lhs
    return out


def reads(node):
    out = set()
    for n in walk(node):
        out |= getattr(n, "reads", set())
    return out


def definitely_assigned(node):
    """Signaux affectés sur tous les chemins d'exécution du nœud."""
    if node is None:
        return set()
    if isinstance(node, Assign):
        return set(node.lhs)
    if isinstance(node, Block):
        out = set()
        for s in node.stmts:
            out |= definitely_assigned(s)
        return out
    if isinstance(node, If):
        if node.els is None:
            return set()
        return definitely_assigned(node.then) & definitely_assigned(node.els)
    if isinstance(node, Case):
        if not any(it.is_default for it in node.items) or not node.items:
            return set()
        sets = [definitely_assigned(it.stmt) for it in node.items]
        return set.intersection(*sets)
    if isinstance(node, For):
        return definitely_assigned(node.body)
    return set()


def enums(toks):
    """[(nom_du_type, [membres], ligne)] des « typedef enum … { … } nom ; »."""
    out, i, n = [], 0, len(toks)
    while i < n - 1:
        if toks[i].text == "typedef" and toks[i + 1].text == "enum":
            j = i + 2
            while j < n and toks[j].text != "{":
                j += 1
            k = j + 1
            members, depth, expect = [], 0, True
            while k < n and not (toks[k].text == "}" and depth == 0):
                x = toks[k].text
                if x in ("(", "["):
                    depth += 1
                elif x in (")", "]"):
                    depth -= 1
                elif x == "," and depth == 0:
                    expect = True
                elif expect and toks[k].kind == "id":
                    members.append(x)
                    expect = False
                k += 1
            if k + 1 < n and toks[k + 1].kind == "id":
                out.append((toks[k + 1].text, members, toks[i].line))
            i = k + 1
        else:
            i += 1
    return out


def connected_signals(toks):
    """Signaux reliés à une connexion d'instance « .port (signal…) »."""
    out = set()
    for i in range(len(toks) - 3):
        if toks[i].text == "." and toks[i + 1].kind == "id" and toks[i + 2].text == "(" and toks[i + 3].kind == "id":
            out.add(toks[i + 3].text)
    return out


def continuous_assigns(toks):
    """[(cible, jetons de l'expression, ligne)] des « assign cible… = expression ; »."""
    out, i, n = [], 0, len(toks)
    while i < n:
        if toks[i].text == "assign":
            j = i + 1
            while j < n and toks[j].text not in ("=", ";"):
                j += 1
            k = j + 1
            while k < n and toks[k].text != ";":
                k += 1
            if j < n and toks[j].text == "=" and toks[i + 1].kind == "id":
                out.append((toks[i + 1].text, toks[j + 1:k], toks[i].line))
            i = k
        else:
            i += 1
    return out
