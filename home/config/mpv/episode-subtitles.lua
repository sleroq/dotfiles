local utils = require 'mp.utils'

local function episode_number(stem)
  local name = stem:gsub('%b[]', ' ')
  local season, episode = name:match '%f[%w]s(%d+)e(%d+)%f[%W]'
  episode = episode
    or name:match '%f[%w]episode[%s._-]*(%d+)%f[%W]'
    or name:match '%f[%w]ep?[%s._-]*(%d+)%f[%W]'
    or name:match '%s%-%s*(%d+)v?%d*%f[%W]'
    or name:match '^%s*(%d+)%f[%W]'
  return tonumber(season), tonumber(episode)
end

local function matches_episode(video_stem, subtitle_stem)
  if subtitle_stem == video_stem or subtitle_stem:sub(1, #video_stem + 1) == video_stem .. '.' then
    return true
  end

  local video_season, video_episode = episode_number(video_stem)
  local sub_season, sub_episode = episode_number(subtitle_stem)
  return video_episode ~= nil
    and video_episode == sub_episode
    and (not video_season or not sub_season or video_season == sub_season)
end

local function matching_subtitles(directory, video_stem)
  local extensions = {}
  for _, extension in ipairs(mp.get_property_native('options/sub-auto-exts', {})) do
    extensions[extension:lower()] = true
  end

  local directories = { directory }
  for _, name in ipairs(utils.readdir(directory, 'dirs') or {}) do
    directories[#directories + 1] = utils.join_path(directory, name)
  end

  local matches = {}
  for _, dir in ipairs(directories) do
    for _, name in ipairs(utils.readdir(dir, 'files') or {}) do
      local stem, extension = name:lower():match '^(.*)%.([^.]+)$'
      if extensions[extension] and matches_episode(video_stem, stem) then
        matches[#matches + 1] = utils.join_path(dir, name)
      end
    end
  end
  table.sort(matches)
  return matches
end

local function load_episode_subtitles()
  local path = mp.get_property('path', '')
  if path == '' or path:find('://', 1, true) or mp.get_property 'options/sub-auto' == 'no' then
    return
  end

  local cwd = mp.get_property 'working-directory'
  local directory, filename = utils.split_path(utils.join_path(cwd, path))
  local video_stem = filename:lower():gsub('%.[^.]+$', '')

  local matches = matching_subtitles(directory, video_stem)
  if #matches == 0 then
    return
  end

  local files = mp.get_property_native('options/sub-files', {})
  for _, subtitle in ipairs(matches) do
    files[#files + 1] = subtitle
  end
  mp.set_property_native('file-local-options/sub-files', files)
end

mp.add_hook('on_load', 50, load_episode_subtitles)
