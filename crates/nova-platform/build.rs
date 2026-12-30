fn main() {
    println!("cargo:rerun-if-changed=native/nova_vaapi.c");
    println!("cargo:rerun-if-changed=native/nova_vaapi.h");

    let libs = ["libavcodec", "libavformat", "libavutil", "libswscale"];
    let mut build = cc::Build::new();
    build
        .file("native/nova_vaapi.c")
        .include("native")
        .flag_if_supported("-std=c99")
        .flag_if_supported("-Wall")
        .flag_if_supported("-Wextra");

    for name in libs {
        let lib = pkg_config::Config::new()
            .cargo_metadata(true)
            .probe(name)
            .unwrap_or_else(|e| panic!("{name} not found via pkg-config: {e}"));
        for inc in lib.include_paths {
            build.include(inc);
        }
    }

    build.compile("nova_vaapi");
}
