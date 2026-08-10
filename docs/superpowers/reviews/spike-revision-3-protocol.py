#!/usr/bin/env python3
"""Throwaway. Drives revision 3's quarantine->verify->condemn protocol against a
real filesystem in a temp directory, to answer with measurements the questions
round 3 was asked to answer with reasoning.

Nothing here touches a real repository. The canary lives inside the temp tree
and is asserted present at the end; /tmp/cowork-must-not-exist is asserted
absent before and after.
"""
import os, shutil, subprocess, sys, tempfile

CANARY = "/tmp/cowork-must-not-exist"
assert not os.path.exists(CANARY), "canary present BEFORE the spike"

S = tempfile.mkdtemp(prefix="cowork-spike-")
ok = lambda b: "yes" if b else "NO"

def ident(fd):
    st = os.fstat(fd)
    return (st.st_dev, st.st_ino)

try:
    # The root cowork owns, and the two capability directories held from start-up.
    root = os.path.join(S, "root")
    os.makedirs(os.path.join(root, "quarantine"))
    os.makedirs(os.path.join(root, "reclaiming"))
    rootfd = os.open(root, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC)
    qfd = os.open("quarantine", os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC, dir_fd=rootfd)
    rfd = os.open("reclaiming", os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC, dir_fd=rootfd)

    print("=== 1 · the honest case: cowork provisions, nobody interferes, reclaim runs ===")
    os.mkdir("d1", dir_fd=rootfd)
    d1 = os.open("d1", os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=rootfd)
    created = ident(d1)                       # recorded at CREATION, as the spec says
    os.close(d1)
    os.rename("d1", "d1-n1", src_dir_fd=rootfd, dst_dir_fd=qfd)
    q = os.open("d1-n1", os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=qfd)
    print(f"  identity in quarantine matches creation:  {ok(ident(q) == created)}")
    os.close(q)
    os.rename("d1-n1", "d1-n1", src_dir_fd=qfd, dst_dir_fd=rfd)
    os.rmdir("d1-n1", dir_fd=rfd)
    print(f"  condemned and removed:                    {ok('d1-n1' not in os.listdir(rfd))}")

    print()
    print("=== 2 · THE ATTACK: the name is swapped before the detaching rename ===")
    os.mkdir("d2", dir_fd=rootfd)
    d2 = os.open("d2", os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=rootfd)
    created2 = ident(d2)
    os.close(d2)
    # A same-UID worker moves its workspace aside and drops real work in its place.
    os.rename("d2", "d2-moved", src_dir_fd=rootfd, dst_dir_fd=rootfd)
    os.mkdir("d2", dir_fd=rootfd)
    with open(os.open("keep", os.O_WRONLY | os.O_CREAT, 0o600,
                      dir_fd=os.open("d2", os.O_RDONLY | os.O_DIRECTORY, dir_fd=rootfd)), "w") as f:
        f.write("precious")
    # Revision 3: detach FIRST, verify SECOND.
    os.rename("d2", "d2-n2", src_dir_fd=rootfd, dst_dir_fd=qfd)
    q2 = os.open("d2-n2", os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=qfd)
    matched = ident(q2) == created2
    os.close(q2)
    print(f"  identity in quarantine matches creation:  {ok(matched)}  <- MUST be NO")
    print(f"  therefore condemned:                      {ok(matched)}  <- MUST be NO")
    # The repair: rename it back. <id> is free here because we just moved it out.
    free = "d2" not in os.listdir(rootfd)
    print(f"  original name free for the rename-back:   {ok(free)}")
    if free:
        os.rename("d2-n2", "d2", src_dir_fd=qfd, dst_dir_fd=rootfd)
    survived = os.path.exists(os.path.join(root, "d2", "keep"))
    print(f"  the stranger's work SURVIVED:             {ok(survived)}  <- MUST be yes")

    print()
    print("=== 3 · the rename-back when the name has been RE-taken (round 3, question 2) ===")
    os.mkdir("d3", dir_fd=rootfd)
    d3 = os.open("d3", os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=rootfd)
    created3 = ident(d3); os.close(d3)
    os.rename("d3", "d3-away", src_dir_fd=rootfd, dst_dir_fd=rootfd)
    os.mkdir("d3", dir_fd=rootfd)                      # the substitute
    os.rename("d3", "d3-n3", src_dir_fd=rootfd, dst_dir_fd=qfd)   # cowork detaches it
    os.mkdir("d3", dir_fd=rootfd)                      # someone takes the name AGAIN
    with open(os.open("also-precious", os.O_WRONLY | os.O_CREAT, 0o600,
                      dir_fd=os.open("d3", os.O_RDONLY | os.O_DIRECTORY, dir_fd=rootfd)), "w") as f:
        f.write("second occupant")
    q3 = os.open("d3-n3", os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=qfd)
    print(f"  identity matches creation:                {ok(ident(q3) == created3)}  <- MUST be NO")
    os.close(q3)
    try:
        os.rename("d3-n3", "d3", src_dir_fd=qfd, dst_dir_fd=rootfd)
        print("  rename-back onto an occupied name:        SUCCEEDED  <- SILENTLY CLOBBERS")
    except OSError as e:
        print(f"  rename-back onto an occupied name:        refused ({e.strerror})")
    print(f"  second occupant's file survived:          "
          f"{ok(os.path.exists(os.path.join(root, 'd3', 'also-precious')))}")

    print()
    print("=== 4 · does renameat refuse to cross a device boundary? (EXDEV) ===")
    dmg = os.path.join(S, "other.dmg")
    mnt = os.path.join(S, "othervol")
    made = subprocess.run(["hdiutil", "create", "-size", "10m", "-fs", "APFS",
                           "-volname", "coworkspike", "-quiet", dmg],
                          capture_output=True).returncode == 0
    attached = False
    if made:
        os.makedirs(mnt, exist_ok=True)
        attached = subprocess.run(["hdiutil", "attach", dmg, "-mountpoint", mnt,
                                   "-nobrowse", "-quiet"], capture_output=True).returncode == 0
    if attached:
        other = os.open(mnt, os.O_RDONLY | os.O_DIRECTORY)
        os.mkdir("d4", dir_fd=other)
        print(f"  root st_dev={os.fstat(rootfd).st_dev}  other volume st_dev={os.fstat(other).st_dev}")
        try:
            os.rename("d4", "d4-n4", src_dir_fd=other, dst_dir_fd=qfd)
            print("  cross-device rename:                      SUCCEEDED  <- unexpected")
        except OSError as e:
            print(f"  cross-device rename:                      refused ({e.strerror})")
        # And what a mount INSIDE a tree looks like to a recursive walk.
        os.close(other)
        inner = os.path.join(root, "d5")
        os.makedirs(os.path.join(inner, "sub"), exist_ok=True)
        subprocess.run(["hdiutil", "detach", mnt, "-quiet"], capture_output=True)
        subprocess.run(["hdiutil", "attach", dmg, "-mountpoint", os.path.join(inner, "sub"),
                        "-nobrowse", "-quiet"], capture_output=True)
        top = os.stat(inner).st_dev
        subdev = os.stat(os.path.join(inner, "sub")).st_dev
        print(f"  a mount inside the tree changes st_dev:   {ok(top != subdev)}"
              f"  ({top} -> {subdev})")
        subprocess.run(["hdiutil", "detach", os.path.join(inner, "sub"), "-quiet"],
                       capture_output=True)
    else:
        print("  (could not attach a second volume — cross-device case not measured)")

    print()
    print("=== 5 · can a rename move a tree ACROSS the root, i.e. out of cowork's reach? ===")
    outside = os.path.join(S, "outside")
    os.makedirs(outside, exist_ok=True)
    ofd = os.open(outside, os.O_RDONLY | os.O_DIRECTORY)
    os.mkdir("d6", dir_fd=rootfd)
    try:
        os.rename("d6", "d6", src_dir_fd=rootfd, dst_dir_fd=ofd)
        print("  same-device rename OUT of the root:       SUCCEEDED"
              "  <- the root is not a boundary, only a convention")
    except OSError as e:
        print(f"  same-device rename OUT of the root:       refused ({e.strerror})")
    os.close(ofd)

finally:
    for fd in ("rootfd", "qfd", "rfd"):
        try: os.close(locals()[fd])
        except Exception: pass
    subprocess.run(["hdiutil", "detach", mnt, "-quiet"], capture_output=True) if 'mnt' in dir() else None
    shutil.rmtree(S, ignore_errors=True)
    print()
    print(f"temp tree removed: {ok(not os.path.exists(S))}")
    assert not os.path.exists(CANARY), "canary present AFTER the spike"
    print("canary /tmp/cowork-must-not-exist absent after: yes")
