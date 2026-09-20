/// The one place cowork's released version is written.
///
/// The git tag is the source of truth; this constant is the build-time copy of
/// it, because an installed binary lives far from any checkout and still has to
/// answer `--version`. `scripts/version.sh` rewrites this file from
/// `git describe`, and `scripts/tests/gate.sh` refuses a tree where the two disagree.
public enum CoworkVersion {
  public static let current = "0.3.0"
}
