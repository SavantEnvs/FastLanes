// Shared helpers for the FastLanes libFuzzer harnesses.
// Each iteration works in its own fresh directory under $TMPDIR (fallback /tmp), removed afterwards,
// so one input's result never depends on another's.
#ifndef MAYHEM_HARNESS_UTIL_HPP
#define MAYHEM_HARNESS_UTIL_HPP

#include <cstdint>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <string>

namespace mayhem {

class ScratchDir {
public:
	ScratchDir() {
		const char* base = std::getenv("TMPDIR");
		std::string tmpl = std::string((base && *base) ? base : "/tmp") + "/fls-fuzz-XXXXXX";
		if (mkdtemp(tmpl.data()) == nullptr) {
			std::abort();
		}
		m_path = tmpl;
	}
	~ScratchDir() {
		std::error_code ec;
		std::filesystem::remove_all(m_path, ec);
	}
	ScratchDir(const ScratchDir&)            = delete;
	ScratchDir& operator=(const ScratchDir&) = delete;

	const std::filesystem::path& path() const { return m_path; }

private:
	std::filesystem::path m_path;
};

inline void write_file(const std::filesystem::path& p, const uint8_t* data, size_t size) {
	std::ofstream out(p, std::ios::binary);
	out.write(reinterpret_cast<const char*>(data), static_cast<std::streamsize>(size));
}

inline void write_file(const std::filesystem::path& p, const std::string& s) {
	write_file(p, reinterpret_cast<const uint8_t*>(s.data()), s.size());
}

} // namespace mayhem

#endif
