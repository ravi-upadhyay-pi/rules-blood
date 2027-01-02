repo(
    name: "rules_blood",
    config: {
        blood: {
            toolchain: "//rules:blood",
        },
    },
)

git_dep("weld_rules", "https://github.com/ravi-upadhyay-pi/weld.git", rev: "caa08e435bed3a06bd575de8087b2d8ecf0262e7")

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
