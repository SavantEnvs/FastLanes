// Fuzzes Connection::read_json: schema.json parsing (type/nullability mapping) and the JSON-lines
// reader, then to_fls. Input layout (FuzzedDataProvider): a length-delimited schema.json text, the
// remainder is the .jsonl data.
#include "fls/connection.hpp"
#include "harness_util.hpp"

#include <exception>
#include <fuzzer/FuzzedDataProvider.h>

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
	FuzzedDataProvider fdp(data, size);
	const std::string  schema = fdp.ConsumeRandomLengthString();
	const std::string  rest   = fdp.ConsumeRemainingBytesAsString();

	mayhem::ScratchDir dir;
	const auto         in_dir = dir.path() / "in";
	std::filesystem::create_directory(in_dir);
	mayhem::write_file(in_dir / "schema.json", schema);
	mayhem::write_file(in_dir / "data.jsonl", rest);

	try {
		auto con = fastlanes::connect();
		con->read_json(in_dir);
		con->to_fls(dir.path() / "out.fls");
	} catch (const std::exception&) {
		// Malformed schema/data is rejected with an exception by the library.
	}
	return 0;
}
