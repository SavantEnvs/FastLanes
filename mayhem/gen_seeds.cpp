// One-off helper (NOT built by build.sh): regenerates the committed .fls seeds for fuzz_read_fls.
//   usage: gen_seeds <out-dir>
// Each seed is a small valid file written by the library from a different schema/data shape.
#include "fls/connection.hpp"

#include <filesystem>
#include <fstream>
#include <string>

namespace fs = std::filesystem;

static void write(const fs::path& p, const std::string& s) {
	std::ofstream(p, std::ios::binary) << s;
}

static void make(const fs::path& out, const char* name, const std::string& schema, const std::string& csv) {
	const fs::path tmp = out / (std::string("tmp_") + name);
	fs::create_directories(tmp / "in");
	write(tmp / "in" / "schema.json", schema);
	write(tmp / "in" / "data.csv", csv);
	auto con = fastlanes::connect();
	con->inline_footer(); // one self-contained file: the harness only has the .fls bytes
	con->read_csv(tmp / "in").to_fls(out / (std::string(name) + ".fls"));
	fs::remove_all(tmp);
}

int main(int argc, char** argv) {
	const fs::path out = argc > 1 ? argv[1] : ".";
	fs::create_directories(out);
	const std::string s3 = R"({"columns":[{"name":"i","type":"BIGINT"},{"name":"d","type":"DOUBLE"},{"name":"s","type":"STRING"}]})";
	std::string       seq, cst, dbl, str;
	for (int k = 0; k < 1100; ++k) {
		seq += std::to_string(k * 3 - 50) + "|" + std::to_string(k) + ".25|w" + std::to_string(k % 7) + "\n";
		cst += "42|1.5|same\n";
		dbl += std::to_string(k) + "|" + std::to_string(k * 0.37) + "|" + std::string(1 + k % 5, 'a' + k % 26) + "\n";
		str += std::to_string(k % 3) + "|0.5|string value number " + std::to_string(k * 7919 % 1000) + "\n";
	}
	make(out, "sequence", s3, seq);
	make(out, "constant", s3, cst);
	make(out, "doubles", s3, dbl);
	make(out, "strings", s3, str);
	make(out, "small", s3, "1|2.5|alpha\n2|-3.25|beta\n3|0.125|gamma\n");
	make(out, "nulls", s3, "1|2.5|\n2|3.5|x\n");
	return 0;
}
