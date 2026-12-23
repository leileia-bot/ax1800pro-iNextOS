#!/usr/bin/env bash
# 只保留最新一条 Release、Tag 和工作流运行记录（当前运行即最新），其余自动清理。
set -euo pipefail

: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY 未设置}"
: "${GITHUB_RUN_ID:?GITHUB_RUN_ID 未设置}"
API="repos/${GITHUB_REPOSITORY}"
log() { echo "[cleanup] $*"; }

retry() {
	local n=1
	while [ "$n" -le 3 ]; do
		if "$@" >/dev/null 2>&1; then return 0; fi
		sleep 2
		n=$((n + 1))
	done
	return 1
}

# 1) 发布页：保留最新一条 Release，删除其余 Release（连带删除其 tag）
KEEP_TAG="$(gh api "${API}/releases/latest" --jq '.tag_name // empty' 2>/dev/null || true)"
if [ -n "$KEEP_TAG" ]; then
	log "保留最新 Release: ${KEEP_TAG}"
	while IFS= read -r tag; do
		[ -n "$tag" ] || continue
		[ "$tag" = "$KEEP_TAG" ] && continue
		log "删除旧 Release: ${tag}"
		if ! retry gh release delete "$tag" --repo "$GITHUB_REPOSITORY" --yes --cleanup-tag; then
			log "WARN: 删除 Release 失败: ${tag}"
		fi
	done < <(gh api --paginate "${API}/releases?per_page=100" --jq '.[].tag_name // empty' 2>/dev/null || true)
else
	log "当前没有 Release，跳过 Release 清理"
fi

# 2) Tags：只保留最新 Release 对应的 tag；没有 Release 时保留最新的一个 tag
if [ -z "$KEEP_TAG" ]; then
	KEEP_TAG="$(gh api "${API}/tags?per_page=1" --jq '.[0].name // empty' 2>/dev/null || true)"
fi
if [ -n "$KEEP_TAG" ]; then
	log "保留 Tag: ${KEEP_TAG}"
	while IFS= read -r tag; do
		[ -n "$tag" ] || continue
		[ "$tag" = "$KEEP_TAG" ] && continue
		enc="$(printf '%s' "$tag" | jq -sRr @uri)"
		log "删除旧 Tag: ${tag}"
		if ! retry gh api -X DELETE "${API}/git/refs/tags/${enc}"; then
			log "WARN: 删除 Tag 失败: ${tag}"
		fi
	done < <(gh api --paginate "${API}/tags?per_page=100" --jq '.[].name // empty' 2>/dev/null || true)
fi

# 3) 工作流运行记录：只保留当前（最新）这一次，删除所有更早的运行
while IFS=' ' read -r rid status; do
	[ -n "${rid:-}" ] || continue
	[ "$rid" -lt "$GITHUB_RUN_ID" ] || continue
	if [ "${status:-}" != "completed" ]; then
		log "取消旧工作流运行: ${rid} (${status:-unknown})"
		gh api -X POST "${API}/actions/runs/${rid}/cancel" >/dev/null 2>&1 || true
		for _ in $(seq 1 30); do
			st="$(gh api "${API}/actions/runs/${rid}" --jq '.status // empty' 2>/dev/null || true)"
			[ "$st" = "completed" ] && break
			sleep 2
		done
	fi
	log "删除旧工作流运行: ${rid}"
	ok=0
	for _ in $(seq 1 6); do
		if gh api -X DELETE "${API}/actions/runs/${rid}" >/dev/null 2>&1; then
			ok=1
			break
		fi
		sleep 3
	done
	[ "$ok" = 1 ] || log "WARN: 删除工作流运行失败: ${rid}"
done < <(gh api --paginate "${API}/actions/runs?per_page=100" --jq '.workflow_runs[] | "\(.id) \(.status)"' 2>/dev/null || true)

# 4) 终检：Release / Tag 各最多 1 条，且不再残留比当前更早的工作流运行
sleep 2
REL_COUNT="$(gh api --paginate "${API}/releases?per_page=100" --jq '.[].id' 2>/dev/null | grep -c . || true)"
TAG_COUNT="$(gh api --paginate "${API}/tags?per_page=100" --jq '.[].name' 2>/dev/null | grep -c . || true)"
REL_COUNT="${REL_COUNT:-0}"; TAG_COUNT="${TAG_COUNT:-0}"
OLD_RUN="$(gh api --paginate "${API}/actions/runs?per_page=100" --jq ".workflow_runs[] | select(.id < ${GITHUB_RUN_ID}) | .id" 2>/dev/null | head -1 || true)"
log "清理完成：releases=${REL_COUNT} tags=${TAG_COUNT} older_runs=${OLD_RUN:-none}"
[ "$REL_COUNT" -le 1 ] || { log "ERROR: 仍有多条 Release"; exit 1; }
[ "$TAG_COUNT" -le 1 ] || { log "ERROR: 仍有多条 Tag"; exit 1; }
[ -z "$OLD_RUN" ] || { log "ERROR: 仍有旧工作流运行: ${OLD_RUN}"; exit 1; }
