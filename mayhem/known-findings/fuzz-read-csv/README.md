# fuzz-read-csv: dropped (upstream bug)

`fuzz_read_csv.cpp` ran `read_csv` -> `to_fls` -> `read_fls` -> `to_csv`. Every valid seed (single column of any type, 1 to ~1100 rows) aborts under ASan in
`fastlanes::enc_analyze_opr<unsigned char,false>::Analyze()` (`src/expression/analyze_operator_impl.hpp:198`, heap-buffer-overflow READ of size 1),
reached through `Connection::spell()` from `to_fls`. `crash-seed00.bin` is the smallest crashing input (byte 0 = column type, rest = CSV). The run
ended with 0 edges. The parser alone is fuzzed by `fuzz_parse_csv`.
