// Functional oracle: known CSV in -> encode to .fls -> decode -> CSV out, compared to known output.
// Prints one "PASS <name>" / "FAIL <name>" line per check; mayhem/test.sh turns those into CTRF counts.
#include "fls/connection.hpp"

#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <sstream>
#include <string>

namespace fs = std::filesystem;

static std::string slurp(const fs::path& p) {
	std::ifstream in(p, std::ios::binary);
	std::stringstream ss;
	ss << in.rdbuf();
	return ss.str();
}

static void spit(const fs::path& p, const std::string& s) {
	std::ofstream out(p, std::ios::binary);
	out << s;
}

static int g_fail = 0;

static void check(const std::string& name, bool ok) {
	std::printf("%s %s\n", ok ? "PASS" : "FAIL", name.c_str());
	if (!ok) {
		g_fail++;
	}
}

// Returns the decoded CSV text for (schema, csv); "<exception: ...>" if the library throws.
static std::string roundtrip(const std::string& schema, const std::string& csv, bool verify = true, bool* verified = nullptr) {
	char tmpl[] = "/tmp/fls-oracle-XXXXXX";
	if (!mkdtemp(tmpl)) {
		return "<mkdtemp failed>";
	}
	const fs::path dir = tmpl;
	std::string    result;
	try {
		fs::create_directory(dir / "in");
		spit(dir / "in" / "schema.json", schema);
		spit(dir / "in" / "data.csv", csv);
		auto con = fastlanes::connect();
		con->read_csv(dir / "in");
		con->to_fls(dir / "out.fls");
		if (verify && verified) {
			fastlanes::Connection c2;
			*verified = c2.verify_fls(dir / "out.fls").success;
		}
		fastlanes::Connection c3;
		c3.read_fls(dir / "out.fls")->to_csv(dir / "round.csv");
		result = slurp(dir / "round.csv");
	} catch (const std::exception& e) {
		result = std::string("<exception: ") + e.what() + ">";
	}
	fs::remove_all(dir);
	return result;
}

int main() {
	const std::string schema3 =
	    R"({"columns":[{"name":"i","type":"BIGINT"},{"name":"d","type":"DOUBLE"},{"name":"s","type":"STRING"}]})";

	{
		const std::string csv = "1|2.5|alpha\n2|-3.25|beta\n3|0.125|gamma\n";
		bool              v   = false;
		const std::string out = roundtrip(schema3, csv, true, &v);
		check("roundtrip_three_typed_columns", out == csv);
		check("verify_fls_accepts_written_file", v);
	}
	{
		// Upstream fix 6f5651d769: a trailing delimiter (empty last field) must neither hang nor drop the row.
		const std::string csv = "1|2.5|\n2|3.5|x\n";
		// An empty string field is stored as NULL and decoded as the text "NULL".
		check("roundtrip_trailing_delimiter_empty_last_field", roundtrip(schema3, csv) == "1|2.5|NULL\n2|3.5|x\n");
	}
	{
		// More than one vector (1024 tuples) so the multi-vector encode/decode path is exercised.
		std::string csv;
		for (int k = 0; k < 2500; ++k) {
			csv += std::to_string(k * 7 - 1000) + "|" + std::to_string(k) + ".5|row" + std::to_string(k % 13) + "\n";
		}
		check("roundtrip_2500_rows", roundtrip(schema3, csv) == csv);
	}
	{
		// Malformed schema is rejected with an exception, not accepted.
		const std::string out = roundtrip("{\"columns\":[{\"name\":\"i\"", "1\n");
		check("malformed_schema_rejected", out.rfind("<exception", 0) == 0);
	}
	return g_fail == 0 ? 0 : 1;
}
