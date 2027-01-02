repo(
    name: "rules_blood",
    config: {
        blood: {
            toolchain: "//rules:blood",
            wasm_ld_dep: "@third_party//zig:wasm_ld",
        },
    },
)

git_dep("weld_rules", "https://github.com/ravi-upadhyay-pi/weld.git", rev: "caa08e435bed3a06bd575de8087b2d8ecf0262e7")
git_dep("third_party", "https://github.com/ravi-upadhyay-pi/third-party.git", rev: "00cd2aa540692bfc2ab4807b925be01a0069388d")

export_file(
    name: "LICENSE",
    src: "LICENSE",
    visibility: ["PUBLIC"],
)

export_file(
    name: "README.md",
    src: "README.md",
    visibility: ["PUBLIC"],
)
