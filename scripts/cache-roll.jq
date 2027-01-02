# =============================================================
# cache-roll.jq —— 从 gh cache list 的 JSON 里挑出「该删的旧代」
#
#   用法：gh cache list -R <repo> --limit 200 --json id,key,createdAt > all.json
#         jq -r -f scripts/cache-roll.jq all.json      → 每行 "<id>	<key>"
#
#   四类 key 的分组方式：
#     构建缓存    ponwrt-<源>-<分支>-<soc>-<mode>-<sha40>      剥末尾 40 位工具链指纹
#     工具链早期  同上 + "-early"                               先剥 -early 再剥指纹
#     dl 缓存     ponwrt-dl-<源>-<分支>-<YYYYWW>               剥末尾 6 位周号
#     ccache 滚动 ponwrt-ccache-<源>-<分支>-<soc>-<mode>-<run_id>-<attempt>
#                                                             剥尾部 -<run_id>-<attempt>
#
#   ★ 每组优先保留「不带 -early 的正式 key」：正式版含编译阶段才带出来的
#     hostpkg，-early 只有 tools/toolchain，仅在超时被 cancel 时保底。
#     不能只按 createdAt 取最新 —— 同指纹重跑时 -early 反而更新，会把完整的
#     正式版删掉。组内一条正式 key 都没有时，才保留 -early。
#   ★ dl 只留最新一代：它只增不减，新一代是旧一代的超集。
#     （前提：只在 make download 成功后才存，见 build-ponwrt.yml。）
#   ★ ccache 滚动缓存每份都是累计快照，只留创建时间最新的一份；
#     组内没有 -early，优先级判断对它无影响。
# =============================================================
[ .[]
  | select(.key | startswith("ponwrt-"))
]
| group_by(.key
    | if startswith("ponwrt-ccache-") then
        sub("-[0-9]+-[0-9]+$"; "")
      else
        (sub("-early$"; "") | sub("-[0-9a-f]{40}$"; "") | sub("-[0-9]{6}$"; ""))
      end)
| map(
    (sort_by(.createdAt) | reverse) as $g
    | ($g | map(select(.key | endswith("-early") | not)) | first) as $keep
    | if $keep then ($g | map(select(.key != $keep.key)))
      else ($g | .[1:])
      end
  )
| flatten
| .[] | [.id, .key] | @tsv
