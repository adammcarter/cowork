// CoworkGrants
//
// Materialise the authority approved for one dispatch, and nothing else.
//
// Credentials, child environment, workspace handles, standing files, provisioned
// directories, teardown permits. It may consume a validated request. It must never
// parse configuration and must never decide lifecycle.
//
// This file exists so the target compiles while it is still empty. Types arrive
// when a behaviour needs them and a failing test asks for them — not before. An
// empty type here would be a guess at an interface nobody has earned yet, and on
// a package this size a guessed interface tends to survive.
