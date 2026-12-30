fn main() {
    println!("cargo:rerun-if-changed=native/nova_pw.c");
    let pw = pkg_config::Config::new()
        .atleast_version("0.3")
        .probe("libpipewire-0.3")
        .expect("libpipewire-0.3 development files are required to build nova-voice");

    let mut build = cc::Build::new();
    build
        .file("native/nova_pw.c")
        .std("c99")
        .flag_if_supported("-Wall")
        .flag_if_supported("-Wextra")
        .flag_if_supported("-Wno-unused-parameter");
    for inc in &pw.include_paths {
        build.include(inc);
    }
    build.compile("nova_pw");
}
