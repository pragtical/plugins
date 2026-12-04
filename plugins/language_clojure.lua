-- mod-version:3
-- Based on the Clojure Reader spec: https://clojure.org/reference/reader
local syntax = require "core.syntax"

syntax.add {
  name = "Clojure",
  files = { "%.clj$", "%.cljs$", "%.cljc$", "%.edn$", "%.bb$" },
  comment = ";",
  non_word_chars        = " \t\n/\\()\"':,.;<>~!@#$%^&*|+=[]{}`?",
  symbol_non_word_chars = " \t\n/\\()\"':,.;<>~!@#$%^&*|+=[]{}`?",
  symbol_pattern = "[%a_][%w_%-]*",
  patterns = {
    -- Comments: ';' to end of line (covers ; ;; ;;;)
    { pattern = ";.*",                              type = "comment"  },

    -- Regex patterns: #"..." (backslashes are literal inside)
    { pattern = { '#"', '"', '\\' },                type = "string"   },

    -- Strings: multi-line; \" and \\ are escapes
    { pattern = { '"', '"', '\\' },                 type = "string"   },

    -- Character literals: \a \newline \u03A9 and \( \+ ...
    { pattern = "\\[%a%d][%w%-]*",                      type = "string"   },
    { pattern = "\\%p",                             type = "string"   },

    -- Symbolic values: ##Inf ##-Inf ##NaN
    { pattern = "##[%w%-]+",                        type = "literal"  },

    -- Keywords: :kw :person/name ::auto-resolved
    { pattern = "::?[%w%%%*%+!_%-?%<%>%=%./':]+",   type = "keyword2" },

    -- Tagged literals: #inst #uuid #foo/bar ...
    { pattern = "#[%a][%w%%%*%+!_%-?%<%>%=.:%'/]*", type = "keyword2" },

    -- Numbers: hex, radix, exponents, ratios, ints, N/M suffixes
    { pattern = "-?0[xX]%x+",                       type = "number"   },
    { pattern = "-?%d+[rR][%w]+",                   type = "number"   },
    { pattern = "-?%d*%.?%d+[eE][-+]?%d+[MN]?",     type = "number"   },
    { pattern = "-?%d+/%d+",                        type = "number"   },
    { pattern = "-?%d*%.?%d+[MN]?",                 type = "number"   },

    -- Symbols: one pattern covering every symbol character, so the
    -- symbols table below can match its entries
    { pattern = "[%a%%%*%+!_%-?%<%>=%./][%w%%%*%+!_%-?%<%>%=.:%'/]*", type = "normal" },

    -- Highlight the first thing after ( as a function
    { pattern = "%(%s*()[%a%%%*%+!_%-?%<%>=%./][%w%%%*%+!_%-?%<%>%=.:%'/]*", type = { "normal", "function" } },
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

    -- Binding and control flow (core macros)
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

    -- Polymorphism and interop (core macros)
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
