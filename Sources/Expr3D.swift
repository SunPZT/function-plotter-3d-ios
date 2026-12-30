import Foundation

struct ExprError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

indirect enum Node3D {
    case constant(Double)
    case x
    case y
    case negate(Node3D)
    case add(Node3D, Node3D)
    case subtract(Node3D, Node3D)
    case multiply(Node3D, Node3D)
    case divide(Node3D, Node3D)
    case power(Node3D, Node3D)
    case call(String, Node3D)

    // 内联求值：避免递归返回协议/对象开销，采样 96x96 时显著更快
    @inline(__always)
    func eval(_ x: Double, _ y: Double) -> Double {
        switch self {
        case .constant(let v): return v
        case .x: return x
        case .y: return y
        case .negate(let a): return -a.eval(x, y)
        case .add(let a, let b): return a.eval(x, y) + b.eval(x, y)
        case .subtract(let a, let b): return a.eval(x, y) - b.eval(x, y)
        case .multiply(let a, let b): return a.eval(x, y) * b.eval(x, y)
        case .divide(let a, let b): return a.eval(x, y) / b.eval(x, y)
        case .power(let a, let b): return Foundation.pow(a.eval(x, y), b.eval(x, y))
        case .call(let name, let arg):
            guard let fn = Node3D.functions[name] else { return .nan }
            return fn(arg.eval(x, y))
        }
    }

    static let functions: [String: (Double) -> Double] = [
        "sin": { sin($0) }, "cos": { cos($0) }, "tan": { tan($0) },
        "cot": { 1 / tan($0) }, "sec": { 1 / cos($0) }, "csc": { 1 / sin($0) },
        "cosec": { 1 / sin($0) },
        "asin": { asin($0) }, "acos": { acos($0) }, "atan": { atan($0) },
        "arcsin": { asin($0) }, "arccos": { acos($0) }, "arctan": { atan($0) },
        "sinh": { sinh($0) }, "cosh": { cosh($0) }, "tanh": { tanh($0) },
        "coth": { 1 / tanh($0) }, "sech": { 1 / cosh($0) }, "csch": { 1 / sinh($0) },
        "ln": { log($0) }, "log": { log10($0) }, "lg": { log10($0) },
        "log10": { log10($0) }, "log2": { log2($0) },
        "sqrt": { sqrt($0) }, "abs": { Swift.abs($0) }, "exp": { exp($0) },
        "floor": { floor($0) }, "ceil": { ceil($0) }, "round": { $0.rounded() },
        "sign": { $0 > 0 ? 1 : ($0 < 0 ? -1 : 0) }, "gamma": { tgamma($0) }
    ]
}

struct Expr3D {
    let root: Node3D
    @inline(__always)
    func eval(_ x: Double, _ y: Double) -> Double { root.eval(x, y) }

    /// 剥离 z= / f(x,y)= 前缀，返回 (纯表达式, 原文)
    static func stripPrefix(_ text: String) -> String {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let patterns = [
            "^[fF]\\s*\\(\\s*x\\s*,\\s*y\\s*\\)\\s*=\\s*",
            "^[zZ]\\s*=\\s*"
        ]
        for p in patterns {
            if let range = s.range(of: p, options: .regularExpression) {
                return String(s[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return s
    }

    static func parse(_ text: String) throws -> Expr3D {
        let clean = stripPrefix(text)
        var parser = try Parser3D(clean)
        let node = try parser.parseExpression()
        guard parser.atEnd else { throw ExprError("表达式有多余内容") }
        return Expr3D(root: node)
    }
}

private struct Parser3D {
    private enum Token: Equatable {
        case number(Double)
        case name(String)
        case symbol(Character)
    }
    private var tokens: [Token]
    private var index = 0

    init(_ text: String) throws {
        tokens = try Parser3D.tokenize(text)
        if tokens.isEmpty { throw ExprError("请输入表达式，例如 sin(x)cos(y)") }
    }
    var atEnd: Bool { index >= tokens.count }

    private static func tokenize(_ text: String) throws -> [Token] {
        var out: [Token] = []
        var i = text.startIndex
        while i < text.endIndex {
            let c = text[i]
            if c == " " || c == "\t" || c == "\n" {
                i = text.index(after: i); continue
            }
            if c.isNumber || c == "." {
                var literal = ""
                while i < text.endIndex, text[i].isNumber || text[i] == "." {
                    literal.append(text[i]); i = text.index(after: i)
                }
                if i < text.endIndex, text[i] == "e" || text[i] == "E" {
                    var j = text.index(after: i)
                    var tail = "e"
                    if j < text.endIndex, text[j] == "+" || text[j] == "-" {
                        tail.append(text[j]); j = text.index(after: j)
                    }
                    var digits = ""
                    while j < text.endIndex, text[j].isNumber {
                        digits.append(text[j]); j = text.index(after: j)
                    }
                    if !digits.isEmpty { literal += tail + digits; i = j }
                }
                guard let v = Double(literal) else { throw ExprError("数字格式不正确") }
                out.append(.number(v)); continue
            }
            if c.isLetter || c == "π" {
                var name = ""
                while i < text.endIndex, text[i].isLetter || text[i] == "π" {
                    name.append(text[i]); i = text.index(after: i)
                }
                out.append(.name(name.lowercased())); continue
            }
            switch c {
            case "+", "-", "*", "/", "^", "(", ")", ",": out.append(.symbol(c))
            case "×", "·": out.append(.symbol("*"))
            case "÷": out.append(.symbol("/"))
            case "−": out.append(.symbol("-"))
            case "（": out.append(.symbol("("))
            case "）": out.append(.symbol(")"))
            default: throw ExprError("无法识别的字符「\(c)」")
            }
            i = text.index(after: i)
        }
        return out
    }

    private func peek() -> Token? { index < tokens.count ? tokens[index] : nil }
    private mutating func advance() { index += 1 }
    private func isSymbol(_ c: Character) -> Bool { peek() == .symbol(c) }
    private func startsPrimary() -> Bool {
        guard let t = peek() else { return false }
        switch t {
        case .number, .name: return true
        case .symbol(let c): return c == "("
        }
    }

    mutating func parseExpression() throws -> Node3D {
        var node = try parseTerm()
        while let t = peek() {
            if t == .symbol("+") { advance(); node = .add(node, try parseTerm()) }
            else if t == .symbol("-") { advance(); node = .subtract(node, try parseTerm()) }
            else { break }
        }
        return node
    }

    private mutating func parseTerm() throws -> Node3D {
        var node = try parseUnary()
        while true {
            if isSymbol("*") { advance(); node = .multiply(node, try parseUnary()) }
            else if isSymbol("/") { advance(); node = .divide(node, try parseUnary()) }
            else if startsPrimary() { node = .multiply(node, try parseUnary()) }  // 省略乘号
            else { break }
        }
        return node
    }

    private mutating func parseUnary() throws -> Node3D {
        if isSymbol("-") { advance(); return .negate(try parseUnary()) }
        if isSymbol("+") { advance(); return try parseUnary() }
        return try parsePower()
    }

    private mutating func parsePower() throws -> Node3D {
        let base = try parsePrimary()
        if isSymbol("^") {
            advance()
            return .power(base, try parseUnary())
        }
        return base
    }

    private mutating func parsePrimary() throws -> Node3D {
        guard let t = peek() else { throw ExprError("表达式不完整") }
        switch t {
        case .number(let v):
            advance(); return .constant(v)
        case .name(var name):
            advance()
            if name == "π" { name = "pi" }
            if isSymbol("(") {
                advance()
                let arg = try parseExpression()
                guard isSymbol(")") else { throw ExprError("缺少右括号") }
                advance()
                guard Node3D.functions[name] != nil else { throw ExprError("未知函数 \(name)") }
                return .call(name, arg)
            }
            switch name {
            case "x": return .x
            case "y": return .y
            case "pi": return .constant(Double.pi)
            case "e": return .constant(2.718281828459045)
            default: throw ExprError("未知符号 \(name)")
            }
        case .symbol(let c) where c == "(":
            advance()
            let inner = try parseExpression()
            guard isSymbol(")") else { throw ExprError("缺少右括号") }
            advance()
            return inner
        default:
            throw ExprError("这里缺少操作数")
        }
    }
}
