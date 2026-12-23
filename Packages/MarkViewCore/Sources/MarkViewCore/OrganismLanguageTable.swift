/// The file names and extensions that identify a source file's language.
enum OrganismLanguageTable {
    static let codeFileNames: [String: String] = [
        "Dockerfile": "dockerfile", "Containerfile": "dockerfile", "Makefile": "shell",
        "GNUmakefile": "shell", "Procfile": "shell", "CMakeLists.txt": "cmake",
        "Gemfile": "ruby", "Rakefile": "ruby", "Podfile": "ruby", "Fastfile": "ruby",
        "Brewfile": "ruby", "Vagrantfile": "ruby", "Jenkinsfile": "groovy",
    ]

    static let codeExtensions: [String: String] = {
        var map: [String: String] = [:]
        func add(_ lang: String, _ exts: String...) { exts.forEach { map[$0] = lang } }
        add("javascript", "js", "mjs", "cjs", "jsx"); add("typescript", "ts", "tsx", "mts", "cts")
        add("python", "py", "pyi", "pyw"); add("go", "go"); add("rust", "rs"); add("swift", "swift")
        add("java", "java"); add("kotlin", "kt", "kts"); add("scala", "scala", "sc"); add("csharp", "cs")
        add("dart", "dart"); add("c", "c")
        add("cpp", "h", "cc", "cpp", "cxx", "hpp", "hh", "hxx", "ino", "cu")
        add("objectivec", "m"); add("objectivecpp", "mm")
        add("ruby", "rb", "rake", "gemspec", "ex", "exs"); add("php", "php"); add("lua", "lua")
        add("shell", "sh", "bash", "zsh", "fish", "ksh", "command")
        add("html", "html", "htm", "vue", "svelte", "xhtml")
        add("css", "css"); add("scss", "scss"); add("less", "less"); add("sass", "sass"); add("sql", "sql")
        add("markdown", "md", "markdown", "mdown", "mkd"); add("json", "json"); add("yaml", "yml", "yaml")
        add("xml", "xml", "plist", "xsd", "xsl", "xslt", "svg"); add("toml", "toml")
        add("perl", "pl", "pm"); add("r", "r"); add("powershell", "ps1", "psm1", "psd1")
        add("protobuf", "proto"); add("diff", "diff", "patch")
        add("properties", "properties", "ini", "cfg", "conf", "env", "editorconfig")
        add("cmake", "cmake"); add("haskell", "hs"); add("clojure", "clj", "cljs", "cljc", "edn")
        add("erlang", "erl", "hrl"); add("groovy", "groovy", "gradle"); add("julia", "jl")
        add("ocaml", "ml", "mli"); add("fsharp", "fs", "fsx", "fsi"); add("crystal", "cr")
        return map
    }()
}
