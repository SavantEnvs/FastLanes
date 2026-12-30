// Fuzzes Connection::read_fls: file header/footer, FlatBuffers table descriptor, rowgroup and column
// descriptors, and the segment/expression decoders reached by materialize() and to_csv().
#include "fls/connection.hpp"
#include "harness_util.hpp"

#include <exception>

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
	mayhem::ScratchDir dir;
	const auto         fls = dir.path() / "data.fls";
	mayhem::write_file(fls, data, size);

	try {
		fastlanes::Connection con;
		auto                  reader = con.read_fls(fls);
		reader->to_csv(dir.path() / "out.csv");
		auto table = reader->materialize();
	} catch (const std::exception&) {
		// Malformed files are rejected with an exception by the library.
	}
	return 0;
}
