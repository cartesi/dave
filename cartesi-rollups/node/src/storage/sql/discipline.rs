// (c) Cartesi and individual authors (see AUTHORS)
// SPDX-License-Identifier: Apache-2.0 (see LICENSE)

//! Source-level guard on the storage discipline: schema.sql holds all
//! the DDL, so the schema hash pin sees every change to it.

#[test]
fn schema_file_is_the_only_ddl_source() {
    fn rust_sources(path: &std::path::Path, sources: &mut Vec<std::path::PathBuf>) {
        for entry in std::fs::read_dir(path).unwrap() {
            let path = entry.unwrap().path();
            if path.is_dir() {
                rust_sources(&path, sources);
            } else if path.extension().and_then(|extension| extension.to_str()) == Some("rs") {
                sources.push(path);
            }
        }
    }

    let storage_src = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("src/storage");
    let markers = [
        ["CREATE", "TABLE"].join(" "),
        ["ALTER", "TABLE"].join(" "),
        ["DROP", "TABLE"].join(" "),
        ["CREATE", "TRIGGER"].join(" "),
        ["DROP", "TRIGGER"].join(" "),
        ["CREATE", "INDEX"].join(" "),
        ["DROP", "INDEX"].join(" "),
        ["CREATE", "VIEW"].join(" "),
        ["DROP", "VIEW"].join(" "),
    ];
    let mut sources = Vec::new();
    rust_sources(&storage_src, &mut sources);

    for path in sources {
        let source = std::fs::read_to_string(&path).unwrap();
        for marker in &markers {
            assert!(
                !source.contains(marker),
                "inline DDL `{marker}` found in {}; keep all DDL in storage/sql/schema.sql",
                path.display()
            );
        }
    }
}
