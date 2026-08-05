# Adversarial Findings

## Summary
BUILDABLE. The terminal mapping survives adversarial review only when `timed_out` and `cancelled` are cause-carrying terminal variants rather than bare states with optional diagnostics: every timeout identifies the measured limit and phase, and every cancellation identifies the orchestrator cause.

## Findings
None

## Survived

### Closing decision on the terminal vocabulary

The mapping is coherent:

- **Delivery blocked until the active turn bound expires** → `timed_out`.
- **EPIPE, short/partial write, lost input channel, or non-timeout writer/control fault** → `cancelled`.
- **A worker ending that already won the station race** → the worker-derived terminal state.
- **Caller cancellation or owner loss** → `cancelled` with their existing causes.

The words remain truthful for these reasons:

1. `timed_out` does not mean “the worker computed too long.” It means one configured measured bound expired. The record must make the winning bound unavoidable:
   ```text
   state: timed_out
   timeout-limit: turn
   timeout-phase: input_delivery
   ```
   For the three-deadline design, `input_delivery` is a phase of the per-turn limit, not a fourth independent deadline. Other examples are `timeout-limit: turn / timeout-phase: worker_execution`, `timeout-limit: input_wait`, and `timeout-limit: total`.

2. `cancelled` does not mean only “a caller asked to cancel.” ADR 018 already uses it for owner/station loss: an orchestrator-caused ending rather than a worker outcome. The cause must likewise be unavoidable:
   ```text
   state: cancelled
   cancellation-cause: input_delivery_fault
   ```
   Other closed causes include `caller_requested`, `owner_loss`, and `shutdown`.

3. An optional provenance field buried in diagnostics is insufficient. The terminal record type and generated wire schema must require the matching cause whenever the terminal state is `timed_out` or `cancelled`. A bare timeout or bare cancellation is invalid. `list` may remain an orientation summary that shows only state, but authoritative `status`, `wait`, persistence, and terminal responses must expose the cause.

### Definitive red-test matrix

#### A. Reviewed session-driver model

1. **Closed driver registry.** Interactive configuration selects only a code-owned driver identifier from a closed reviewed registry.

2. **No configuration-authored framing.** Configuration cannot provide delimiters, regexes, completion strings, parser templates, JSON paths, shell fragments, callbacks, or success rules.

3. **Protocol-centric drivers.** Driver identity describes a wire protocol family, not merely a vendor name.

4. **Vendor reuse only on exact protocol match.** Two vendors may share one driver only when their actual input, result, close, and error behavior matches the reviewed contract.

5. **Near-match refused.** A CLI that almost matches a driver is not admitted interactively through ad hoc flags; it needs a reviewed adapter or new driver.

6. **One-shot unaffected.** A backend without a reviewed session driver remains usable in one-shot mode.

7. **Interactive refusal before side effects.** `dispatch(interactive: true)` is refused before record creation or launch when no compatible driver is declared.

8. **Driver owns transport.** The driver explicitly owns whether the session uses stdin, an endpoint stream, another descriptor, or an in-process transport.

9. **Driver owns initial task delivery.** The driver states whether turn 1 is delivered through argv, stdin framing, endpoint request, or another reviewed mechanism.

10. **Driver owns reply framing.** Subsequent reply framing belongs to the driver and is not inferred from initial task delivery.

11. **Driver owns close semantics.** `finish` uses the driver’s reviewed close operation: EOF, protocol close frame, endpoint close request, or another closed mechanism.

12. **Driver owns turn-result protocol.** The result verb, version, encoding, bounds, and validation are part of the driver.

13. **Driver owns partial-frame semantics.** The contract states whether a partial frame is inert and how EOF/cancel during a frame is handled.

14. **Driver owns message bounds.** Raw and fully encoded reply limits are fixed per driver.

15. **Driver owns transfer deadline behavior.** The driver’s writer participates in the common turn limit and cancellation protocol.

16. **No generic mini-language driver.** A nominally generic driver cannot regain configuration-authored grammar through “parameters.”

17. **Parameters are inert and bounded.** Driver parameters may select bounded data only; they cannot change parser control flow, outcome rules, framing grammar, or close behavior.

18. **In-process adapter preferred.** Adapters are in-process unless an external process is unavoidable.

19. **External adapter launch integrity.** Any adapter executable is frozen to an absolute launch path and passes the shipped spawn-seam refusal.

20. **Adapter capability provenance.** An adapter-backed session is still `declared_unverified` without a reviewed handshake.

#### B. Frozen driver compatibility

21. **Driver ID frozen at launch.** The dispatch record and guardian carry the driver identifier selected for that session.

22. **Driver version frozen at launch.** The exact reviewed driver version is stored, not only a mutable name.

23. **Compatibility fingerprint frozen.** The fingerprint includes transport, task delivery, reply-frame version, turn-result version, close protocol, and relevant compatibility facts.

24. **Config reload cannot change a live session.** `reply` and `finish` use the frozen driver, never the latest configuration snapshot.

25. **Upgrade cannot reinterpret a session.** A cowork upgrade that changes driver semantics does not silently reuse the same fingerprint.

26. **Unavailable frozen driver refused.** If a restarted binary cannot supply the driver implementation required by a live snapshot, management is refused by name rather than using a different driver.

27. **Capabilities exposes declared driver.** `capabilities` shows the currently configured driver ID/version with `declared_unverified` provenance.

28. **Status exposes actual frozen driver.** `status` shows the live dispatch’s driver ID/version and compatibility fingerprint.

29. **List omits driver detail.** `list` remains an orientation surface and does not absorb the frozen fingerprint.

30. **No secret fingerprint inputs.** The compatibility fingerprint excludes credentials, task text, free-form configuration, and other secrets.

31. **Human-readable and exact evidence separate.** Driver ID/version explains the protocol; the fingerprint proves exact equality.

#### C. Input framing and bounds

32. **stdin is treated as a byte stream.** No test assumes one write equals one read or one read equals one reply.

33. **Embedded newline fixture.** A reply containing LF/CR does not create extra messages unless the reviewed driver explicitly defines and escapes them.

34. **Adjacent replies cannot merge.** Two sequential frames remain distinct at the worker parser.

35. **One frame may span many writes.** Writer chunking does not change message meaning.

36. **Many frames may share reads.** Worker-side parsing handles coalesced transport reads.

37. **No delimiter ambiguity.** Every possible raw reply is representable without colliding with frame syntax.

38. **Initial task framing pinned.** Turn 1 uses the driver’s exact initial-delivery contract.

39. **Reply framing pinned.** Turns 2+ use the reviewed subsequent-input contract.

40. **Raw message byte bound.** Oversized caller input is refused before durable admission.

41. **Encoded frame byte bound.** Expansion after framing cannot exceed the driver limit.

42. **Bound after transformation.** JSON quoting, escaping, headers, checksums, base64, or other framing expansion is counted after encoding.

43. **Maximum expansion fixture.** Inputs that maximize framing expansion still produce a bounded complete frame.

44. **No partial logical message release.** The driver does not expose an actionable prefix if transfer stops mid-frame.

45. **Whole-frame construction bounded.** Frame construction itself cannot allocate without a hard ceiling.

46. **Raw reply never display-escaped before delivery.** The list/status renderer cannot rewrite bytes sent to the worker.

47. **Displayed reply facts are escaped.** Any diagnostic derived from caller reply text uses the shipped display renderer and `-display` naming.

48. **Reply body not echoed in admission response.** The acknowledgement contains metadata, not the raw message.

#### D. Turn identity and declarations

49. **Initial task is turn 1.** Interactive dispatch durably assigns turn ID 1 before releasing initial task content.

50. **No zero turn.** Turn ID 0 is invalid.

51. **No absent turn.** `reply` and `finish` cannot omit `expected-turn-id`.

52. **No wildcard turn.** There is no `latest`, `current`, `any`, or wildcard shortcut.

53. **Turn IDs monotonic.** Each accepted reply mints exactly the next checked turn ID.

54. **Turn IDs unique per dispatch.** No ID is reused within one conversation.

55. **Turn-ID overflow refused.** The counter does not wrap.

56. **Turn-ID rollback refused.** Restored malformed state cannot move the counter backwards.

57. **Turn ID is not authorization.** Documentation identifies it as a concurrency token, not a secret or capability.

58. **Trust boundary enforced elsewhere.** A caller’s authority to manage the dispatch is checked at the station/tool boundary.

59. **Awaited turn visible.** `status`/`wait` in `awaiting_input` show `awaiting-reply-to-turn`.

60. **Current admitted turn visible.** Pending/running records show the admitted/current turn ID.

61. **Neutral declaration verb.** The worker emits `turn_result`, not `turn_complete`.

62. **Closed turn outcome.** `turn_result` carries exactly `succeeded` or `failed`.

63. **Turn result correlated.** Every `turn_result` carries the exact turn ID.

64. **Successful result transition.** `turn_result(n, succeeded)` may move only the current interactive running turn to `awaiting_input`.

65. **Failed result transition.** `turn_result(n, failed)` competes as the worker-failure observation and may end the dispatch `failed`.

66. **Stale result refused.** A declaration for an older turn is refused and recorded.

67. **Future result refused.** A declaration for a not-yet-admitted turn is refused and recorded.

68. **Duplicate result refused.** Replaying the same turn result cannot create a second transition.

69. **`needs_input` remains terminal.** In interactive mode it ends the dispatch and means the worker is gone.

70. **`blocked` remains terminal.** It never aliases `awaiting_input`.

71. **One physical channel, distinct verbs.** The same declaration descriptor may carry terminal and turn events, but the typed messages are disjoint.

#### E. Expected-turn reply and finish races

72. **Reply requires exact expected turn.** `reply(id, expected-turn-id, message)` checks state and awaited turn.

73. **Finish requires exact expected turn.** `finish(id, expected-turn-id)` checks the same facts.

74. **Stale reply refused before persistence.** A mismatched expected turn creates no journal entry and releases no bytes.

75. **Stale finish refused before terminal claim.** It cannot close a later conversation turn.

76. **Two racing replies, one winner.** Two replies with the same expected turn produce exactly one durable admission.

77. **Losing reply named refusal.** The other receives `staleTurn` or the frozen equivalent.

78. **Reply versus finish race, one winner.** For the same awaited turn, exactly one operation claims it.

79. **Reply after full intervening cycle refused.** A delayed reply observed before an earlier turn cannot land after another complete reply/result cycle.

80. **Finish after full intervening cycle refused.** A delayed finish cannot close a later turn.

81. **Reply while delivery pending refused.** There is no queue.

82. **Reply while running refused.** The caller cannot answer a worker turn that has not completed.

83. **Finish while delivery pending refused.** Finish acts only from the exact awaited turn.

84. **Finish while running refused.** Existing illegal-transition behavior remains.

85. **Cancel remains unconditional.** Cancel targets whatever current work exists and does not require an expected turn.

86. **Expected-turn comparison generation-bound.** The claim checks the same durable record generation it updates.

#### F. Durable reply admission and wire response

87. **Admission before bytes.** No reply frame byte may be released before the admission record is durably committed.

88. **Admission includes predecessor.** The journal records `in-response-to-turn`.

89. **Admission includes new turn ID.** The journal records the newly minted turn.

90. **Admission includes pending transfer.** Initial input-transfer state is `pending`.

91. **Admission is generation-specific.** The journal entry identifies dispatch generation.

92. **Admission response is not called delivered.** `sent`, `delivered`, `received`, and generic `acknowledged` are absent.

93. **Required admission wire facts.** The response contains the equivalent of:
   ```text
   reply-admission: committed
   in-response-to-turn: N
   turn-id: N+1
   input-transfer: pending
   ```

94. **Response does not claim worker receipt.** No field says the worker read, parsed, or acted.

95. **Fast worker cannot rewrite admission fact.** Later lifecycle progress before response serialization does not change what was acknowledged.

96. **Lifecycle state labelled as observation.** If included, use `state-at-response` or a normal current record whose timing is explicitly observational.

97. **Lost response after admission remains ambiguous.** Retrying is not treated as exactly-once.

98. **Status exposes recovery facts.** The caller can inspect predecessor turn, admitted turn, transfer state, generation, and terminal evidence.

99. **No unsolicited second reply response.** Later transfer failure is learned through `status` and `wait`.

100. **No raw-message recovery echo.** Recovery evidence does not expose the reply body.

#### G. Cancellable asynchronous writer

101. **Writer off station actor.** Blocking transport work never occupies the lifecycle ordering point.

102. **Station remains responsive under full pipe.** A worker that stops reading cannot block cancel admission.

103. **Nonblocking or cancellable writes.** The driver writer can stop after a terminal claim.

104. **Write deadline bounded.** Delivery participates in the per-turn deadline.

105. **Partial-byte accounting bounded.** Diagnostics may record bounded transfer facts without exposing content.

106. **Cancel before reply claim.** If cancel wins first, reply is refused with no bytes released.

107. **Reply claim before cancel.** Cancel may still win the terminal race and abort pending transfer.

108. **No bytes after terminal claim.** The writer stops releasing frame bytes after cancellation/timeout wins.

109. **Full-pipe regression.** A frame larger than available pipe capacity does not deadlock the station.

110. **Worker-never-reads regression.** Delivery expires or is cancelled under the defined bound.

111. **EPIPE regression.** EPIPE becomes a station observation, not a worker verdict.

112. **Short-write regression.** Short writes are retried or settled according to the reviewed writer contract; they are never mistaken for complete delivery.

113. **Internal writer fault regression.** A driver/writer error follows the non-timeout control-fault path.

#### H. Three measured deadlines

114. **Turn limit starts for delivery.** The per-turn monotonic bound begins at the defined admission/delivery point.

115. **Turn limit continues through execution.** Successful transfer does not reset the same turn’s total active-work limit unless ADR 019 explicitly defines separate sub-budgets.

116. **Turn phase recorded.** A turn timeout identifies `input_delivery` or `worker_execution`.

117. **Input-wait limit starts in `awaiting_input`.** It does not run while a turn is active.

118. **Input-wait limit stops on reply/finish claim.** The exact state transition controls it.

119. **Total-session limit starts once.** It covers the entire interactive dispatch.

120. **Replies do not reset total.** A caller cannot keep a session alive forever by replying.

121. **Turn limit resets per accepted turn.** Each new turn gets its configured active-turn bound.

122. **Input-wait expiry is terminal.** It claims `timed_out` before containment.

123. **Input-wait provenance required.** Every such row carries `timeout-limit: input_wait`.

124. **Total expiry provenance required.** Every total timeout carries `timeout-limit: total`.

125. **Execution timeout provenance required.** Active worker execution carries `timeout-limit: turn` and `timeout-phase: worker_execution`.

126. **Delivery timeout provenance required.** Blocked input transfer carries `timeout-limit: turn` and `timeout-phase: input_delivery`.

127. **No bare timeout record.** `state: timed_out` without required timeout cause is unrepresentable/refused.

128. **Timer race serialized.** Reply, finish, cancel, turn result, worker exit, owner loss, input-wait timeout, turn timeout, and total timeout compete through the station.

#### I. Four-way terminal mapping

129. **Delivery deadline mapping.** Turn deadline wins during input transfer → `timed_out(turn/input_delivery)`.

130. **Non-timeout transfer fault mapping.** EPIPE, channel loss, partial-write fault, or internal writer fault wins → `cancelled(input_delivery_fault)`.

131. **Worker outcome mapping.** A worker ending already observed and claimed retains the worker-derived terminal state.

132. **Caller cancel mapping.** Caller cancellation remains `cancelled(caller_requested)`.

133. **Owner-loss mapping.** Owner/station loss remains `cancelled(owner_loss)` or the shipped exact cause.

134. **Shutdown mapping.** Clean station shutdown retains its existing cancellation cause.

135. **No bare cancellation record.** `state: cancelled` without a required closed cause is invalid.

136. **EPIPE does not imply worker failure.** No failure verdict is inferred from a closed input pipe.

137. **EPIPE versus reaper, worker first.** Worker ending wins when its terminal claim is first.

138. **EPIPE versus reaper, input fault first.** Cancellation wins when input-delivery fault claims first.

139. **Late loser retained as evidence.** The later observation can affect settlement/diagnostics but cannot rewrite terminal state.

140. **Delivery timeout versus caller cancel.** Exactly one terminal claim wins; provenance identifies the winner.

141. **Delivery fault versus total timeout.** Exactly one wins under station ordering.

142. **No new terminal member.** The six-state terminal vocabulary remains unchanged.

#### J. Containment and retained evidence

143. **Input fault contains live worker.** After cancellation claim, ordinary containment stops the still-live session.

144. **Timeout contains live worker.** After timeout claim, ordinary timeout containment runs.

145. **Containment cannot rewrite outcome.** Worker exit caused by cowork’s signal cannot become worker failure.

146. **Prior output retained.** Output captured before the input fault remains available.

147. **Last successful turn retained.** Its turn ID and outcome remain true evidence.

148. **Faulted admitted turn retained.** The current turn’s pending/fault/uncertain transfer evidence remains visible.

149. **No turn-output boundary invented.** Continuous stdout/stderr is not falsely partitioned by declaration arrival.

150. **Settlement remains orthogonal.** EOF, transcript settlement, containment, and persistence facts do not disappear behind terminal state.

#### K. Turn journal admission and settlement

151. **Compact journal permitted.** Per-turn durability may use a compact generation-bound journal rather than rewriting the entire record.

152. **Admission flush required.** `pending` is durable before any external delivery.

153. **Successful settlement durable.** Complete frame transfer is recorded durably with the transition to `running`.

154. **Fault settlement durable.** Non-timeout transfer fault is recorded durably with the cancellation claim.

155. **Timeout settlement durable.** Delivery-timeout evidence is recorded with the timeout claim.

156. **No third standalone write required.** Settlement rides with the truthful running/terminal update.

157. **Second write not omitted.** Memory-only `complete`/`running` cannot be exposed as durable truth.

158. **Crash before any transfer.** Durable state remains `pending`, later reconciled without claiming delivery.

159. **Crash during partial transfer.** Recovery records transfer `uncertain`.

160. **Crash after transport write before settlement.** Recovery still records `uncertain`, not complete.

161. **Complete is transport-limited.** `input-transfer: complete` means cowork completed the reviewed transport frame write, not worker receipt.

162. **Fault basis closed.** `fault` carries a bounded closed reason.

163. **Uncertain basis closed.** Owner loss/crash provenance explains why completion cannot be established.

164. **Turn ID survives terminal settlement.** Recovery can correlate pending and late evidence.

165. **Worker not resumable after owner loss.** Durable turn identity is not advertised as live-session restoration.

166. **Journal generation checks.** Admission and settlement cannot apply to a stale record generation.

167. **No duplicate admission for same awaited turn.** Journal uniqueness enforces the one-winner rule.

168. **Group commit safety.** Any future batching releases no reply bytes before the admission batch is durably flushed.

#### L. Finish semantics

169. **Finish requires `awaiting_input`.** It is invalid during delivery/running/terminal states.

170. **Finish requires matching expected turn.** Stale finish is refused.

171. **Finish claims before close action.** The station establishes the terminal ending according to ADR 018 before performing the driver close/containment operation.

172. **Close protocol driver-owned.** stdin EOF is not assumed for endpoint or other drivers.

173. **stdin close exactly once.** The owned writer endpoint is closed once for stdin sessions.

174. **Worker ignores EOF case bounded.** Finish does not wait forever for cooperative exit.

175. **Worker exits dirty after finish.** Settlement records what occurred without rewriting the preserved last successful turn contrary to ADR 018’s finish rule.

176. **Finish versus cancel race.** Exactly one terminal claimant wins.

177. **Finish versus timeout race.** Exactly one claimant wins with cause.

178. **Finish versus stale delayed request.** Expected turn prevents closing a later session turn.

#### M. Collision with shipped capabilities

179. **Interactive provenance from descriptor.** `capabilities` never hardcodes session support.

180. **Interactive vocabulary honest.** `interactive: not_declared | declared_unverified`.

181. **Resume separate.** `resume: not_declared | declared_unverified`.

182. **Driver identity shown.** Declared driver ID/version appears with interactive provenance.

183. **No capability promotion.** Metadata or configuration admission does not promote interactive support to verified.

184. **Rejected backend behavior unchanged.** A configuration-rejected backend cannot advertise usable interactive driver facts.

185. **Adapter launch evidence included.** External adapters obey capabilities/launch-integrity evidence.

#### N. Collision with shipped list and filtering

186. **`awaiting_input` added to state enum.** Persistence, rendering, schema, and filter validation accept it.

187. **Pending delivery represented honestly.** If modeled as a state, add it everywhere; if orthogonal, list/status render the fact without inventing a state.

188. **Closed state filter updated.** `list(state: awaiting_input)` is accepted.

189. **Canonical filter encoding updated.** New state vocabulary participates in fingerprinting.

190. **Old records remain readable.** Mixed roots with pre-session records decode normally.

191. **New session records do not become damage rows.** Shipped list readers understand the version.

192. **Three-valued filtering retained.** Damaged session facts produce unknown membership rather than false.

193. **Final row bounds retained.** New turn/transfer/cause lines remain within the proven encoded maximum.

194. **No raw reply in list.** The orientation surface never leaks message text.

#### O. Collision with shipped launch integrity and escaping

195. **Session helper absolute path.** Every adapter/helper process image passes the absolute-path spawn guard.

196. **No workspace capture reintroduced.** A planted adapter executable in the workspace cannot run.

197. **PATH policy unchanged.** Session drivers do not consult operator shell PATH.

198. **Ordinary reply rawness preserved.** The display renderer is not used on the worker-bound frame.

199. **Rendered diagnostics safe.** Any worker/caller text shown through status/logs uses token escaping and bidi isolation.

200. **Structural display names.** Transformed text uses `-display` keys.

201. **Closed protocol values unescaped by construction.** Turn IDs, driver IDs if validated, states, outcomes, timeout kinds, and causes use bounded canonical vocabularies.

#### P. Reply/output separation

202. **Reply returns no stdout/stderr.** Its response is admission evidence only.

203. **Declaration cannot delimit output.** Cross-descriptor read order is never used as a turn boundary.

204. **Output remains continuous.** `output` later exposes retained stream evidence independently.

205. **Background output after result handled.** Late bytes remain output evidence and do not reopen the turn.

206. **No “turn transcript complete” claim.** Unless a future ordered protocol adds a watermark, no exact per-turn byte range is stated.

#### Q. Real-wire and process journeys

207. **Three-turn happy path.** Interactive dispatch turn 1, reply turns 2 and 3, successful results, then finish.

208. **One-shot regression.** stdin-slurping one-shot worker still receives EOF and completes.

209. **Interactive stdin remains open.** It stays open across successful turns and closes only through finish/cancel/timeout/fault.

210. **argv-initial plus stdin-reply driver.** Initial task and later reply channels follow the reviewed matrix.

211. **Endpoint driver journey.** No stdin assumptions leak into endpoint sessions.

212. **Embedded-newline reply journey.** One reply remains one frame.

213. **Large bounded reply journey.** Maximum raw and encoded reply transfers successfully.

214. **Oversized raw reply refused.** No journal entry or bytes.

215. **Oversized framed reply refused.** Expansion cannot bypass the bound.

216. **Two replies race.** One admission and one named refusal.

217. **Reply and finish race.** One winner for the same expected turn.

218. **Stale reply after complete intervening turn.** Refused before persistence.

219. **Stale finish after complete intervening turn.** Refused before claim.

220. **Full pipe plus cancel.** Cancel remains responsive and stops transfer.

221. **Worker exits mid-write.** Both EPIPE/reaper arrival orders are pinned.

222. **Delivery deadline journey.** Terminal timeout carries turn/input-delivery cause.

223. **Input-wait deadline journey.** Terminal timeout carries input-wait cause.

224. **Total deadline journey.** Terminal timeout carries total cause.

225. **Non-timeout writer fault journey.** Terminal cancellation carries input-delivery-fault cause.

226. **Owner loss during pending transfer.** Terminal owner-loss cancellation plus transfer uncertainty.

227. **Crash after complete write before durable settlement.** Transfer remains uncertain.

228. **Prior output preserved after fault.** Output and last successful turn remain visible.

229. **Lost reply MCP response.** Status exposes durable admission and transfer state; blind retry is not exactly-once.

230. **Fast turn result before response serialization.** Admission response remains semantically correct.

231. **Needs-input during interactive turn.** Dispatch ends terminal `needs_input`; it does not await another reply.

232. **Blocked during interactive turn.** Dispatch ends terminal `blocked`.

233. **Failed turn result.** Station claims worker-derived `failed`.

234. **Late declaration after cancellation.** It cannot rewrite the terminal state.

235. **Driver config reload mid-session.** Live session continues under frozen driver.

236. **Driver implementation unavailable.** Reply/finish refuse rather than change protocol.

237. **Real MCP admission wire.** Exact required fields and no overclaiming vocabulary.

238. **Real status wire.** Awaited turn, current turn, transfer state, driver, terminal causes, and settlement facts render coherently.

239. **Real wait wire.** Later asynchronous fault wakes bounded wait and returns the durable record.

240. **Real capabilities wire.** Interactive/resume provenance and driver identity are descriptor-backed.

241. **Real list wire.** `awaiting_input` and pending-transfer facts render without raw reply text.

242. **Server survives invariant refusals.** Stale turn, unsupported driver, writer fault, and invalid transitions do not crash the resident station.

## Confidence & Gaps
The design is buildable, not proven implemented. The closing verdict depends on terminal provenance being structurally mandatory rather than optional diagnostics. I have not inspected the final ADR 031 schemas, turn-journal format, station command APIs, timer type, cancellation-cause enum, `status`/`wait` wire grammar, declaration-channel schema, writer implementation, list state migration, or capability descriptor fields. The red station must drive the real binary and durable store for the race, crash, and uncertainty cases; unit tests of helper functions are not enough.
