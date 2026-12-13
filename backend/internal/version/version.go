package version

var (
	Version = "1.20.29"
	Repo    = "4kercc/CLICD"
)

func Current() string {
	if Version == "" {
		return "1.20.29"
	}
	return Version
}
