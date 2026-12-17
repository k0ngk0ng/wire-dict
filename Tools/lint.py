import ast
import io
import re
import sys
import tokenize
from pathlib import Path


rules = {
    ".swift": ({"Sources", "Tests", "iOS"}, r"[A-Z][A-Za-z0-9]*", r"^\s*(?://|/\*)|\b(?:try!|fatalError\(|unsafeBitCast\([^,]+,\s*to:\s*UnsafePointer)"),
    ".c": ({"Sources"}, r"[A-Z][A-Za-z0-9]*", r"//|/\*|\b(?:gets|sprintf|strcpy|system)\s*\("),
    ".h": ({"Sources","iOS"}, r"[A-Z][A-Za-z0-9]*", r"//|/\*|\b(?:gets|sprintf|strcpy|system)\s*\("),
    ".py": ({"Tools", "Tests"}, r"[a-z][a-z0-9_]*", r"^\s*(?:exec|eval)\s*\("),
    ".sh": ({"Tools", "Tests"}, r"[a-z][a-z0-9_]*", r"^\s*(?:#|eval\s|sudo\s|rm\s+-\w*f)"),
    ".yml": ({".github/workflows"}, r"[a-z][a-z0-9-]*", r"^\s*#|^\s*permissions:\s*write-all|^\s*pull_request_target:"),
    ".js": ({"Resources"}, r"[a-z][a-zA-Z0-9]*", r"^\s*(?://|/\*)|\beval\("),
}
errors = []


def report(path, detail):
    errors.append(f"{path} · {detail}")


def check_names(path, content):
    if path.suffix == ".py":
        tree = ast.parse(content)
        tokens = tokenize.generate_tokens(io.StringIO(content).readline)
        if any(token.type == tokenize.COMMENT for token in tokens):
            report(path, "禁止代码注释")
        for node in ast.walk(tree):
            if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)) and not re.fullmatch(r"[a-z][a-z0-9_]*", node.name):
                report(path, node.name)
    if path.suffix in (".c", ".h"):
        for name in re.findall(r"^(?:static\s+)?int16_t \*(\w+)\(", content, re.M):
            if not re.fullmatch(r"gd_[a-z0-9_]+", name):
                report(path, name)
    if path.suffix == ".sh":
        for name in re.findall(r"^(\w+)\s*\(\)", content, re.M):
            if not re.fullmatch(r"[a-z][a-z0-9_]*", name):
                report(path, name)
    if path.suffix == ".swift":
        if re.search(r"^\s*(?:[^\"#\n]+)\s+//", content, re.M):
            report(path, "禁止行尾注释")
        for name in re.findall(r"^\s*function\s+(\w+)\(", content, re.M):
            if not re.fullmatch(r"[a-z][a-zA-Z0-9]*", name):
                report(path, name)
        if re.search(r"\beval\(", content):
            report(path, "禁止动态脚本")


def check(path):
    if path.name in {".build", ".git", "Results", "Release"} and path.parent == Path("."):
        return
    if path.is_symlink():
        report(path, "不允许源码链接")
    elif path.is_dir():
        for child in path.iterdir():
            check(child)
    elif path.suffix in rules:
        parents, name, banned = rules[path.suffix]
        if str(path.parent) not in parents or not re.fullmatch(name, path.stem):
            report(path, "检查目录或文件命名")
        data = path.read_text()
        if re.search(banned, data, re.M):
            report(path, "包含禁用写法")
        check_names(path, data)


check(Path("."))
if errors:
    sys.exit("\n".join(errors))
print("项目目录、命名和禁用写法检查通过")
