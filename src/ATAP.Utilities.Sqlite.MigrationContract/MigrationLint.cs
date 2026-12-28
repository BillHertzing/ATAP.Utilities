using System;
using System.Collections.Generic;
using System.Linq;

namespace ATAP.Utilities.Sqlite.MigrationContract;

/// <summary>The rule a script broke (design §3.3).</summary>
public enum MigrationLintRule
{
    /// <summary><c>BEGIN</c>, <c>COMMIT</c>, <c>END</c>, <c>ROLLBACK</c>, <c>SAVEPOINT</c>, <c>RELEASE</c>: the migrator owns the transaction.</summary>
    TransactionControl,

    /// <summary><c>VACUUM</c>, <c>ATTACH</c>, <c>DETACH</c>.</summary>
    FileLevelStatement,

    /// <summary>A pragma the migrator owns or this design removed.</summary>
    ForbiddenPragma,

    /// <summary>Any reference to <c>MigrationHistory</c> or <c>MigrationTarget</c>.</summary>
    OwnedTableReference,

    /// <summary><c>load_extension</c>.</summary>
    LoadExtension,

    /// <summary>The script can't be tokenized: an unterminated comment, string or quoted identifier.</summary>
    Unparseable,
}

/// <summary>One violation, with the 1-based top-level statement and line where it was found.</summary>
public sealed record MigrationLintViolation(MigrationLintRule Rule, int Statement, int Line, string Token)
{
    public override string ToString() => $"statement {Statement}, line {Line}: {Rule} ({Token})";
}

/// <summary>
/// The statement lint (design §3.3). It tokenizes with SQLite's lexical rules and never matches text inside a comment
/// or a string literal. Quoted identifiers (<c>"…"</c>, <c>[…]</c>, <c>`…`</c>) are never keywords, but their names are
/// still matched against the owned-table and <c>load_extension</c> rules, so quoting can't hide a reference [A: the
/// design drops quoted identifiers entirely; this is stricter].
/// </summary>
public static class MigrationLint
{
    private static readonly HashSet<string> TransactionKeywords =
        new(StringComparer.OrdinalIgnoreCase) { "BEGIN", "COMMIT", "END", "ROLLBACK", "SAVEPOINT", "RELEASE" };

    private static readonly HashSet<string> FileLevelKeywords =
        new(StringComparer.OrdinalIgnoreCase) { "VACUUM", "ATTACH", "DETACH" };

    private static readonly HashSet<string> ForbiddenPragmas = new(StringComparer.OrdinalIgnoreCase)
    {
        "journal_mode", "locking_mode", "foreign_keys", "writable_schema", "user_version", "application_id",
    };

    internal enum TokenKind { Word, QuotedIdentifier, Other, Semicolon }

    internal readonly record struct Token(TokenKind Kind, string Text, int Line);

    /// <summary>All violations in <paramref name="sql"/>; empty when the script passes.</summary>
    public static IReadOnlyList<MigrationLintViolation> Check(string sql)
    {
        ArgumentNullException.ThrowIfNull(sql);
        var violations = new List<MigrationLintViolation>();
        List<Token> tokens;
        try
        {
            tokens = Tokenize(sql);
        }
        catch (FormatException error)
        {
            violations.Add(new(MigrationLintRule.Unparseable, 0, 0, error.Message));
            return violations;
        }

        var number = 0;
        foreach (var statement in SplitStatements(tokens))
        {
            number++;
            var first = statement[0];
            if (first.Kind == TokenKind.Word)
            {
                if (TransactionKeywords.Contains(first.Text))
                    violations.Add(new(MigrationLintRule.TransactionControl, number, first.Line, first.Text));
                else if (FileLevelKeywords.Contains(first.Text))
                    violations.Add(new(MigrationLintRule.FileLevelStatement, number, first.Line, first.Text));
                else if (first.Text.Equals("PRAGMA", StringComparison.OrdinalIgnoreCase) && PragmaName(statement) is { } pragma &&
                         ForbiddenPragmas.Contains(pragma.Text))
                    violations.Add(new(MigrationLintRule.ForbiddenPragma, number, pragma.Line, pragma.Text));
            }

            foreach (var token in statement.Where(t => t.Kind is TokenKind.Word or TokenKind.QuotedIdentifier))
            {
                if (MigrationContractDdl.IsOwnedTable(token.Text))
                    violations.Add(new(MigrationLintRule.OwnedTableReference, number, token.Line, token.Text));
                else if (token.Text.Equals("load_extension", StringComparison.OrdinalIgnoreCase))
                    violations.Add(new(MigrationLintRule.LoadExtension, number, token.Line, token.Text));
            }
        }
        return violations;
    }

    /// <summary>Throws <see cref="MigrationContractException"/> naming every violation, or returns.</summary>
    public static void Require(MigrationScript script)
    {
        ArgumentNullException.ThrowIfNull(script);
        var violations = Check(script.Text);
        if (violations.Count > 0)
            throw new MigrationContractException(MigrationContractFailure.LintViolation,
                $"{script.ScriptName} breaks the migration lint: {string.Join("; ", violations)}.");
    }

    // PRAGMA [schema.]name …: the name is the word after the optional "schema." prefix.
    private static Token? PragmaName(IReadOnlyList<Token> statement)
    {
        if (statement.Count < 2 || statement[1].Kind is not (TokenKind.Word or TokenKind.QuotedIdentifier))
            return null;
        if (statement.Count >= 4 && statement[2] is { Kind: TokenKind.Other, Text: "." } &&
            statement[3].Kind is TokenKind.Word or TokenKind.QuotedIdentifier)
            return statement[3];
        return statement[1];
    }

    /// <summary>
    /// Splits into top-level statements on <c>;</c>. Inside a <c>CREATE [TEMP] TRIGGER</c> body (<c>BEGIN … END</c>)
    /// semicolons don't split; <c>CASE … END</c> inside the body is counted so its <c>END</c> doesn't close the body.
    /// </summary>
    internal static IEnumerable<List<Token>> SplitStatements(IReadOnlyList<Token> tokens)
    {
        var current = new List<Token>();
        var inTriggerBody = false;
        var caseDepth = 0;
        foreach (var token in tokens)
        {
            if (token.Kind == TokenKind.Semicolon && !inTriggerBody)
            {
                if (current.Count > 0)
                    yield return current;
                current = [];
                continue;
            }

            current.Add(token);
            if (token.Kind != TokenKind.Word)
                continue;
            if (!inTriggerBody)
            {
                if (token.Text.Equals("BEGIN", StringComparison.OrdinalIgnoreCase) && current.Count > 1 && IsCreateTrigger(current))
                {
                    inTriggerBody = true;
                    caseDepth = 0;
                }
            }
            else if (token.Text.Equals("CASE", StringComparison.OrdinalIgnoreCase))
            {
                caseDepth++;
            }
            else if (token.Text.Equals("END", StringComparison.OrdinalIgnoreCase))
            {
                if (caseDepth > 0)
                    caseDepth--;
                else
                    inTriggerBody = false;
            }
        }
        if (current.Count > 0)
            yield return current;
    }

    private static bool IsCreateTrigger(List<Token> statement)
    {
        if (statement.Count < 2 || !statement[0].Text.Equals("CREATE", StringComparison.OrdinalIgnoreCase) ||
            statement[0].Kind != TokenKind.Word)
            return false;
        var second = statement[1];
        if (second.Kind != TokenKind.Word)
            return false;
        if (second.Text.Equals("TRIGGER", StringComparison.OrdinalIgnoreCase))
            return true;
        return (second.Text.Equals("TEMP", StringComparison.OrdinalIgnoreCase) ||
                second.Text.Equals("TEMPORARY", StringComparison.OrdinalIgnoreCase)) &&
               statement.Count > 2 && statement[2].Kind == TokenKind.Word &&
               statement[2].Text.Equals("TRIGGER", StringComparison.OrdinalIgnoreCase);
    }

    /// <summary>SQLite's lexical rules, keeping only words, quoted identifiers, semicolons and other punctuation.</summary>
    internal static List<Token> Tokenize(string sql)
    {
        var tokens = new List<Token>();
        var line = 1;
        var i = 0;
        while (i < sql.Length)
        {
            var c = sql[i];
            if (c == '\n')
            {
                line++;
                i++;
            }
            else if (char.IsWhiteSpace(c) || c == '﻿')
            {
                i++;
            }
            else if (c == '-' && At(sql, i + 1) == '-')
            {
                while (i < sql.Length && sql[i] != '\n')
                    i++;
            }
            else if (c == '/' && At(sql, i + 1) == '*')
            {
                var end = sql.IndexOf("*/", i + 2, StringComparison.Ordinal);
                // SQLite accepts a block comment left open at the end of input; that can only hide text, so refuse it.
                if (end < 0)
                    throw new FormatException($"unterminated block comment at line {line}");
                line += Count(sql, i, end, '\n');
                i = end + 2;
            }
            else if (c == '\'')
            {
                i = SkipQuoted(sql, i, '\'', ref line, out _);
            }
            else if (c is '"' or '`')
            {
                var start = line;
                i = SkipQuoted(sql, i, c, ref line, out var name);
                tokens.Add(new(TokenKind.QuotedIdentifier, name, start));
            }
            else if (c == '[')
            {
                var end = sql.IndexOf(']', i + 1);
                if (end < 0)
                    throw new FormatException($"unterminated [identifier] at line {line}");
                tokens.Add(new(TokenKind.QuotedIdentifier, sql[(i + 1)..end], line));
                line += Count(sql, i, end, '\n');
                i = end + 1;
            }
            else if (c == ';')
            {
                tokens.Add(new(TokenKind.Semicolon, ";", line));
                i++;
            }
            else if (IsWordStart(c))
            {
                var start = i;
                while (i < sql.Length && IsWordPart(sql[i]))
                    i++;
                tokens.Add(new(TokenKind.Word, sql[start..i], line));
            }
            else if (char.IsAsciiDigit(c))
            {
                // Numbers, including 1e5 and 0x1F; never keywords.
                while (i < sql.Length && (char.IsAsciiLetterOrDigit(sql[i]) || sql[i] is '.' or '_'))
                    i++;
                tokens.Add(new(TokenKind.Other, "number", line));
            }
            else
            {
                tokens.Add(new(TokenKind.Other, c.ToString(), line));
                i++;
            }
        }
        return tokens;
    }

    private static int SkipQuoted(string sql, int i, char quote, ref int line, out string content)
    {
        var start = line;
        var builder = new System.Text.StringBuilder();
        var j = i + 1;
        while (true)
        {
            if (j >= sql.Length)
                throw new FormatException($"unterminated {quote}…{quote} starting at line {start}");
            var c = sql[j];
            if (c == quote)
            {
                if (At(sql, j + 1) == quote)
                {
                    builder.Append(quote);
                    j += 2;
                    continue;
                }
                content = builder.ToString();
                return j + 1;
            }
            if (c == '\n')
                line++;
            builder.Append(c);
            j++;
        }
    }

    private static char At(string s, int i) => i < s.Length ? s[i] : '\0';

    private static int Count(string s, int from, int to, char c)
    {
        var n = 0;
        for (var k = from; k < to && k < s.Length; k++)
            if (s[k] == c)
                n++;
        return n;
    }

    // SQLite identifiers: letters, digits, '_', '$' and any character above 0x7F; never start with a digit or '$'.
    private static bool IsWordStart(char c) => char.IsAsciiLetter(c) || c == '_' || c > '\u007F';
    private static bool IsWordPart(char c) => char.IsAsciiLetterOrDigit(c) || c is '_' or '$' || c > '\u007F';
}
