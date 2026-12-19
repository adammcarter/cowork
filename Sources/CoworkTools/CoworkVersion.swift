/// The one place cowork's released version is written.
///
/// The git tag is the source of truth; this constant is the build-time copy of
/// it, because an installed binary lives far from any checkout and still has to
/// answer `--version`. It is edited by hand when a release is prepared, and
/// `scripts/tests/version-matches-tag.sh` refuses a TAGGED tree where the tag
/// and this constant disagree. Between releases the constant runs ahead of the
/// newest tag: that is what preparing a release looks like.
public enum CoworkVersion {
  public static let current = "1.0.0"
}
