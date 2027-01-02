repo(
    name: "rules_blood",
    config: {
        blood: {
            toolchain: "//rules:blood",
        },
    },
)

git_dep("weld_rules", "https://github.com/ravi-upadhyay-pi/weld.git", branch: "main")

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
