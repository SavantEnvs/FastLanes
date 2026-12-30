// Fuzzes Connection::read_csv (CSV parser, per-type ingestion), then the encoder + .fls writer
// (to_fls) and the reader/decoder round trip (read_fls -> to_csv).
// Input: byte 0 selects the type of the table's single column (index into kTypes), the rest is the
// CSV file. One column keeps every delimiter-free line a well-formed row, so the fuzzer spends its
// time in the parser and the type ingestion rather than on the column-count assert.
#include "fls/connection.hpp"
#include "harness_util.hpp"

#include <exception>

static const char* const kTypes[] = {"STRING", "BIGINT", "DOUBLE", "TIMESTAMP", "DATE", "FLOAT", "INTEGER", "SMALLINT"};
static constexpr size_t  kNumTypes = sizeof(kTypes) / sizeof(kTypes[0]);

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
	if (size < 1) {
		return -1; // no type selector byte
	}
	const std::string schema =
	    std::string(R"({"columns":[{"name":"c","type":")") + kTypes[data[0] % kNumTypes] + R"(","nullability":"NULL"}]})";

	mayhem::ScratchDir dir;
	const auto         in_dir = dir.path() / "in";
	std::filesystem::create_directory(in_dir);
	mayhem::write_file(in_dir / "schema.json", schema);
	mayhem::write_file(in_dir / "data.csv", data + 1, size - 1);

	try {
		auto con = fastlanes::connect();
		con->read_csv(in_dir);
		const auto fls = dir.path() / "out.fls";
		con->to_fls(fls);
		fastlanes::Connection con2;
		auto                  reader = con2.read_fls(fls);
		reader->to_csv(dir.path() / "round.csv");
	} catch (const std::exception&) {
		// Malformed input is rejected with an exception by the library; that is the expected path.
	}
	return 0;
}
