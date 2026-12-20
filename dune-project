(lang dune 3.20)
(using menhir 3.0)
(name kambr)
(version 0.8.0)
(generate_opam_files true)

(package
 (name kambr)
 (maintainers "Kieran Hannigan")
 (authors "Kieran Hannigan")
 (license LicenseRef-MIT-SLOP)
 (homepage "https://kambr.over-yonder.tech")
 (bug_reports "https://github.com/overyonder/kambr/issues")
 (source (github overyonder/kambr))
 (synopsis "Kambr: A vector-first language for predictable SIMD")
 (description "Kambr makes predicated SIMD execution a first-class language construct.
Tines mark the lanes that take part in each calculation. A sweep selects the result
for each lane on native CPUs and the WebAssembly SIMD virtual machine.")
 (depends
  (ocaml (>= 5.1.0))
  base-unix
  (menhir (>= 20231231))
  (ppx_deriving (>= 6.0.0))
  (js_of_ocaml (>= 6.0.0))
  (js_of_ocaml-ppx (>= 6.0.0))
  (cmdliner (>= 1.2.0))))
