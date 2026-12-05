-- mod-version:3
-- Based on the Clojure Reader spec: https://clojure.org/reference/reader
local syntax = require "core.syntax"

syntax.add {
  name = "Clojure",
  files = { "%.clj$", "%.cljs$", "%.cljc$", "%.edn$", "%.bb$" },
  comment = ";",
  non_word_chars        = " \t\n/\\()\"':,.;<~@#$%^&|+=[]{}`",
  symbol_non_word_chars = " \t\n/\\()\"':,.;<~@#$%^&|+=[]{}`",
  symbol_pattern = "[%a_][%w_%-%?!>&*]*",
  patterns = {
    -- Comments
    { pattern = ";.*",                              type = "comment"  },
    -- Regex patterns
    { pattern = { '#"', '"', '\\' },                type = "string"   }, -- #"..."
    -- Strings
    { pattern = { '"', '"', '\\' },                 type = "string"   },
    -- Character literals
    { pattern = "\\[%a%d][%w-]*",                   type = "string"   }, -- \a \newline \u03A9
    { pattern = "\\%p",                             type = "string"   }, -- \( \+
    -- Symbolic values
    { pattern = "##[%w-]+",                         type = "literal"  }, -- ##Inf ##-Inf ##NaN
    -- Keywords
    { pattern = "::?[%w-%%*+!_?<>=./':]+",   type = "keyword2" }, -- :kw :person/name ::auto-resolved ::keyword
    -- Tagged literals
    { pattern = "#[%a][%w-%%*+!_?<>=.:'/]*", type = "keyword2" }, -- #inst #uuid #foo/bar
    -- Numbers
    { pattern = "-?0[xX]%x+",                       type = "number"   }, -- hex 0x2a 0XFF -0x10
    { pattern = "-?%d+[rR][%w]+",                   type = "number"   }, -- radix 2r101010 8R52 36r16
    { pattern = "-?%d*%.?%d+[eE][-+]?%d+[M]?",      type = "number"   }, -- exponents, M suffixes 1e10 2.5E-3
    { pattern = "-?%d+/%d+",                        type = "number"   }, -- ratios 22/7 -355/113
    { pattern = "-?%d*%.?%d+[MN]?",                 type = "number"   }, -- ints, octal, N/M suffixes 42 -17 052 42N 1.5M
    -- Symbols
    { pattern = "[%a-%%*+!_?<>=./][%w-%%*+!_?<>=.:'/]*", type = "normal" },
    -- Highlight the first thing after ( as a function
    { pattern = "%(%s*()[%a-%%*+!_?<>=./][%w-%%*+!_?<>=.:'/]*", type = { "normal", "function" } },
  },

  symbols = {
    -- Reader literals
    ["true"]         = "literal",
    ["false"]        = "literal",
    ["nil"]          = "literal",

    -- Special forms
    ["def"]           = "keyword",
    ["if"]            = "keyword",
    ["do"]            = "keyword",
    ["let*"]          = "keyword",
    ["fn*"]           = "keyword",
    ["loop*"]         = "keyword",
    ["recur"]         = "keyword",
    ["quote"]         = "keyword",
    ["var"]           = "keyword",
    ["throw"]         = "keyword",
    ["try"]           = "keyword",
    ["catch"]         = "keyword",
    ["finally"]       = "keyword",
    ["new"]           = "keyword",
    ["set!"]          = "keyword",
    ["monitor-enter"] = "keyword",
    ["monitor-exit"]  = "keyword",

    -- Definitions and namespaces
    ["defn"]         = "keyword",
    ["defn-"]        = "keyword",
    ["defmacro"]     = "keyword",
    ["defonce"]      = "keyword",
    ["definline"]    = "keyword",
    ["defmulti"]     = "keyword",
    ["defmethod"]    = "keyword",
    ["defprotocol"]  = "keyword",
    ["defrecord"]    = "keyword",
    ["deftype"]      = "keyword",
    ["defstruct"]    = "keyword",
    ["definterface"] = "keyword",
    ["declare"]      = "keyword",
    ["ns"]           = "keyword",
    ["in-ns"]        = "keyword",
    ["create-ns"]    = "keyword",
    ["gen-class"]    = "keyword",
    ["alias"]        = "keyword",

    -- Binding and control flow
    ["fn"]           = "keyword",
    ["let"]          = "keyword",
    ["letfn"]        = "keyword",
    ["loop"]         = "keyword",
    ["for"]          = "keyword",
    ["doseq"]        = "keyword",
    ["dotimes"]      = "keyword",
    ["while"]        = "keyword",
    ["when"]         = "keyword",
    ["when-not"]     = "keyword",
    ["when-let"]     = "keyword",
    ["when-some"]    = "keyword",
    ["when-first"]   = "keyword",
    ["if-let"]       = "keyword",
    ["if-not"]       = "keyword",
    ["if-some"]      = "keyword",
    ["case"]         = "keyword",
    ["cond"]         = "keyword",
    ["condp"]        = "keyword",
    ["cond->"]       = "keyword",
    ["cond->>"]      = "keyword",
    ["as->"]         = "keyword",
    ["some->"]       = "keyword",
    ["some->>"]      = "keyword",
    ["->"]           = "keyword",
    ["->>"]          = "keyword",
    ["doto"]         = "keyword",
    ["and"]          = "keyword",
    ["or"]           = "keyword",
    ["binding"]      = "keyword",
    ["with-open"]    = "keyword",
    ["with-out-str"] = "keyword",
    ["with-redefs"]  = "keyword",
    ["dosync"]       = "keyword",
    ["locking"]      = "keyword",
    ["time"]         = "keyword",
    ["comment"]      = "keyword",
    ["delay"]        = "keyword",
    ["lazy-seq"]     = "keyword",
    ["lazy-cat"]     = "keyword",
    ["future"]       = "keyword",

    -- Polymorphism and interop
    ["reify"]           = "keyword",
    ["proxy"]           = "keyword",
    ["extend"]          = "keyword",
    ["extend-type"]     = "keyword",
    ["extend-protocol"] = "keyword",
    ["specify"]         = "keyword",
    ["specify!"]        = "keyword",

    -- Loading
    ["require"]   = "keyword",
    ["use"]       = "keyword",
    ["import"]    = "keyword",
    ["refer"]     = "keyword",
    ["load"]      = "keyword",
    ["load-file"] = "keyword",
  },
}
