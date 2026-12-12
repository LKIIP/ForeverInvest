local _, ns = ...

--------------------------------------------------------------------------------
-- Classic Stock-Style Graph Widget (Zero External Libraries, Strictly Pooled)
-- Features:
--   - Shaded area fill beneath the price curve (green in profit / red at loss)
--   - Crisp 1.8px stock line + subtle vertical & horizontal gridlines
--   - Small 4x4 scan-point pips (with generous 12x12 hover hitboxes)
--   - Snap-to-scan vertical + horizontal hover crosshair & live P&L tooltip
--   - Dashed orange break-even baseline + right-edge latest price pill
--------------------------------------------------------------------------------

local GRAPH_PADDING_LEFT = 62
local GRAPH_PADDING_RIGHT = 52
local GRAPH_PADDING_TOP = 24
local GRAPH_PADDING_BOTTOM = 28
local AREA_SLICE_COUNT = 64

local function ApplyVerticalAreaFade(tex, r, g, b)
    if tex.SetGradient and CreateColor then
        local ok = pcall(function()
            tex:SetColorTexture(1, 1, 1, 1)
            tex:SetGradient("VERTICAL", CreateColor(r, g, b, 0.02), CreateColor(r, g, b, 0.22))
        end)
        if ok then return end
    end
    tex:SetColorTexture(r, g, b, 0.12)
end

-- Builds calendar-aligned X-axis ticks (exact hours, midnights, Mondays, or 1st-of-month)
local function BuildCalendarTicks(tMin, tMax, plotW)
    local ticks = {}
    local tSpan = tMax - tMin
    if tSpan <= 0 then
        return ticks
    end

    local maxTicks = math.max(2, math.min(10, math.floor(plotW / 62)))

    if tSpan <= 36 * 3600 then
        -- Intraday (e.g. 24h): snap to exact local hour boundaries
        local steps = { 1, 2, 3, 4, 6, 8, 12 }
        local stepH = 12
        for _, s in ipairs(steps) do
            if math.floor(tSpan / (s * 3600)) <= maxTicks then
                stepH = s
                break
            end
        end
        local d = date("*t", tMin)
        local startH
        if d.min > 0 or d.sec > 0 then
            startH = (math.floor(d.hour / stepH) + 1) * stepH
        else
            startH = math.ceil(d.hour / stepH) * stepH
        end
        local cur = { year = d.year, month = d.month, day = d.day, hour = startH, min = 0, sec = 0 }
        local ts = time(cur)
        local guard = 0
        while ts and ts <= tMax and guard < 40 do
            guard = guard + 1
            if ts >= tMin then
                local td = date("*t", ts)
                local lbl = (td.hour == 0) and date("%m/%d", ts) or date("%H:%M", ts)
                table.insert(ticks, { t = ts, label = lbl })
            end
            cur.hour = cur.hour + stepH
            ts = time(cur)
        end
    elseif tSpan <= 14 * 86400 then
        -- Multi-day (e.g. 7d): snap strictly to local midnight (00:00) of each day
        local steps = { 1, 2, 3 }
        local stepD = 3
        for _, s in ipairs(steps) do
            if math.floor(tSpan / (s * 86400)) <= maxTicks then
                stepD = s
                break
            end
        end
        local d = date("*t", tMin)
        local cur = { year = d.year, month = d.month, day = d.day, hour = 0, min = 0, sec = 0 }
        local ts = time(cur)
        if ts < tMin then
            cur.day = cur.day + 1
            ts = time(cur)
        end
        local guard = 0
        while ts and ts <= tMax and guard < 40 do
            guard = guard + 1
            table.insert(ticks, { t = ts, label = date("%m/%d", ts) })
            cur.day = cur.day + stepD
            ts = time(cur)
        end
    elseif tSpan <= 60 * 86400 then
        -- ~1M view: snap to Mondays at 00:00 (weekly boundaries)
        local d = date("*t", tMin)
        local cur = { year = d.year, month = d.month, day = d.day, hour = 0, min = 0, sec = 0 }
        local ts = time(cur)
        if ts < tMin then
            cur.day = cur.day + 1
            ts = time(cur)
        end
        -- Advance to next Monday (wday: 1=Sun, 2=Mon, ..., 7=Sat)
        local td = date("*t", ts)
        local daysToMon = (2 - td.wday) % 7
        if daysToMon > 0 then
            cur.day = cur.day + daysToMon
            ts = time(cur)
        end
        local guard = 0
        while ts and ts <= tMax and guard < 20 do
            guard = guard + 1
            table.insert(ticks, { t = ts, label = date("%m/%d", ts) })
            cur.day = cur.day + 7
            ts = time(cur)
        end
    else
        -- 1Y / All view: snap to the 1st of each calendar month (or quarter/year) at 00:00
        local approxMonths = tSpan / (30.4375 * 86400)
        local steps = { 1, 2, 3, 6, 12 }
        local stepM = 12
        for _, s in ipairs(steps) do
            if math.floor(approxMonths / s) <= maxTicks then
                stepM = s
                break
            end
        end
        local d = date("*t", tMin)
        local cur = { year = d.year, month = d.month, day = 1, hour = 0, min = 0, sec = 0 }
        local ts = time(cur)
        if ts < tMin then
            cur.month = cur.month + 1
            ts = time(cur)
        end
        local guard = 0
        while ts and ts <= tMax and guard < 30 do
            guard = guard + 1
            local td = date("*t", ts)
            local lbl
            if stepM >= 12 then
                lbl = date("%Y", ts)
            elseif td.month == 1 or approxMonths > 14 then
                lbl = date("%b '%y", ts)
            else
                lbl = date("%b", ts)
            end
            table.insert(ticks, { t = ts, label = lbl })
            cur.month = cur.month + stepM
            ts = time(cur)
        end
    end

    -- Fallback for very narrow spans (< 1 hour) where no boundary lands inside
    if #ticks < 2 then
        ticks = {
            { t = tMin, label = (tSpan <= 36 * 3600) and date("%H:%M", tMin) or date("%m/%d", tMin) },
            { t = tMax, label = (tSpan <= 36 * 3600) and date("%H:%M", tMax) or date("%m/%d", tMax) },
        }
    end

    return ticks
end

function ns.CreateGraphWidget(parent)
    local graph = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    graph:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true,
        tileSize = 32,
        edgeSize = 12,
        insets = { left = 3, right = 3, top = 3, bottom = 3 },
    })
    graph:SetBackdropColor(0.06, 0.07, 0.09, 0.92)
    graph:SetBackdropBorderColor(0.55, 0.46, 0.28, 0.85)

    graph.lines = {}
    graph.secondaryLines = {}
    graph.areaSlices = {}
    graph.gridLines = {}
    graph.vGridLines = {}
    graph.yLabels = {}
    graph.xLabels = {}
    graph.dots = {}
    graph.refLineSegments = {}

    -- Empty state text
    graph.emptyText = graph:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    graph.emptyText:SetPoint("CENTER", graph, "CENTER", 0, 0)
    graph.emptyText:SetTextColor(0.6, 0.65, 0.72)
    graph.emptyText:SetText("No price history yet.\nRun an Auctionator scan or add an investment.")

    -- Legend (top-right, leaving room for timeframe dropdown)
    graph.legendMarket = graph:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    graph.legendMarket:SetPoint("TOPRIGHT", graph, "TOPRIGHT", -78, -8)
    graph.legendMarket:SetText("|cff3ddc84-- Market|r   |cffffd100-- Break-Even|r   |cffcccccc· Scan|r")

    -- Title (top-left)
    graph.titleText = graph:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    graph.titleText:SetPoint("TOPLEFT", graph, "TOPLEFT", 12, -8)
    graph.titleText:SetTextColor(1.0, 0.82, 0.0)

    -- 5 low-key horizontal grid lines + Y-axis labels
    for i = 1, 5 do
        local gl = graph:CreateLine(nil, "BACKGROUND")
        gl:SetThickness(1)
        gl:SetColorTexture(0.32, 0.36, 0.44, 0.35)
        graph.gridLines[i] = gl

        local lbl = graph:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        lbl:SetJustifyH("RIGHT")
        lbl:SetTextColor(0.58, 0.63, 0.72)
        graph.yLabels[i] = lbl
    end

    -- 12 pooled vertical grid lines + X-axis calendar-aligned labels
    for i = 1, 12 do
        local vgl = graph:CreateLine(nil, "BACKGROUND")
        vgl:SetThickness(1)
        vgl:SetColorTexture(0.32, 0.36, 0.44, 0.28)
        vgl:Hide()
        graph.vGridLines[i] = vgl

        local lbl = graph:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        lbl:SetJustifyH("CENTER")
        lbl:SetTextColor(0.58, 0.63, 0.72)
        lbl:Hide()
        graph.xLabels[i] = lbl
    end

    -- Pooled shaded area slices under the stock curve
    for i = 1, AREA_SLICE_COUNT do
        local slice = graph:CreateTexture(nil, "BORDER")
        slice:Hide()
        graph.areaSlices[i] = slice
    end

    -- Dashed break-even reference line
    for i = 1, 26 do
        local seg = graph:CreateLine(nil, "ARTWORK")
        seg:SetThickness(1.2)
        seg:SetColorTexture(1.0, 0.72, 0.30, 0.80)
        seg:Hide()
        graph.refLineSegments[i] = seg
    end

    -- Hover crosshair (vertical + horizontal hairlines)
    graph.crossV = graph:CreateLine(nil, "ARTWORK")
    graph.crossV:SetThickness(1)
    graph.crossV:SetColorTexture(0.75, 0.82, 0.92, 0.35)
    graph.crossV:Hide()

    graph.crossH = graph:CreateLine(nil, "ARTWORK")
    graph.crossH:SetThickness(1)
    graph.crossH:SetColorTexture(0.75, 0.82, 0.92, 0.28)
    graph.crossH:Hide()

    -- Right-edge latest price pill
    graph.latestTag = CreateFrame("Frame", nil, graph, "BackdropTemplate")
    graph.latestTag:SetSize(46, 16)
    graph.latestTag:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\Buttons\\WHITE8x8",
        edgeSize = 1,
    })
    graph.latestTag.text = graph.latestTag:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    graph.latestTag.text:SetPoint("CENTER")
    graph.latestTag:Hide()

    local function AcquireLine(index)
        if not graph.lines[index] then
            local line = graph:CreateLine(nil, "OVERLAY")
            line:SetThickness(1.8)
            graph.lines[index] = line
        end
        return graph.lines[index]
    end

    local function AcquireSecondaryLine(index)
        if not graph.secondaryLines[index] then
            local line = graph:CreateLine(nil, "ARTWORK")
            line:SetThickness(1.6)
            graph.secondaryLines[index] = line
        end
        return graph.secondaryLines[index]
    end

    local function AcquireScanPip(index)
        if not graph.dots[index] then
            -- Generous 12x12 invisible hover target with a small crisp 4x4 scan indicator inside
            local dot = CreateFrame("Button", nil, graph)
            dot:SetSize(12, 12)

            local bucketBorder = dot:CreateTexture(nil, "BORDER")
            bucketBorder:SetSize(8, 8)
            bucketBorder:SetPoint("CENTER")
            bucketBorder:SetColorTexture(1.0, 0.82, 0.20, 0.95)
            bucketBorder:Hide()
            dot.bucketBorder = bucketBorder

            local bucketBg = dot:CreateTexture(nil, "ARTWORK")
            bucketBg:SetSize(6, 6)
            bucketBg:SetPoint("CENTER")
            bucketBg:SetColorTexture(0.06, 0.07, 0.09, 1.0)
            bucketBg:Hide()
            dot.bucketBg = bucketBg

            local ring = dot:CreateTexture(nil, "ARTWORK")
            ring:SetSize(7, 7)
            ring:SetPoint("CENTER")
            ring:SetColorTexture(1, 1, 1, 0.9)
            ring:Hide()
            dot.ring = ring

            local pip = dot:CreateTexture(nil, "OVERLAY")
            pip:SetSize(4, 4)
            pip:SetPoint("CENTER")
            pip:SetColorTexture(1, 1, 1, 1)
            dot.tex = pip

            dot:SetScript("OnEnter", function(self)
                if not self.pointData then
                    return
                end
                local d = self.pointData
                local isBucket = d.isDailyBucket or d.isMergedBucket
                self.ring:SetSize(isBucket and 10 or 7, isBucket and 10 or 7)
                self.ring:Show()
                self.tex:SetSize(5, 5)

                if d.plotBottom and d.plotTop and d.plotLeft and d.plotRight then
                    graph.crossV:SetStartPoint("BOTTOMLEFT", d.sx, d.plotBottom)
                    graph.crossV:SetEndPoint("BOTTOMLEFT", d.sx, d.plotTop)
                    graph.crossV:Show()
                    graph.crossH:SetStartPoint("BOTTOMLEFT", d.plotLeft, d.sy)
                    graph.crossH:SetEndPoint("BOTTOMLEFT", d.plotRight, d.sy)
                    graph.crossH:Show()
                end

                local anchor = "ANCHOR_TOP"
                if d.plotLeft and d.plotRight and d.sx and d.sx > (d.plotLeft + (d.plotRight - d.plotLeft) * 0.65) then
                    anchor = "ANCHOR_TOPLEFT"
                end
                GameTooltip:SetOwner(self, anchor)
                GameTooltip:ClearLines()
                if d.mode == "percent" then
                    if d.isBaseline then
                        GameTooltip:AddLine("Window Start: " .. date("%Y-%m-%d %H:%M", d.t), 1, 1, 1)
                        GameTooltip:AddDoubleLine("Cumulative ROI:", "0.0%", 0.75, 0.8, 0.88, 1, 1, 1)
                    else
                        local header
                        if d.isDailyBucket then
                            header = string.format("%s  (%d sale%s)", date("%Y-%m-%d", d.t), d.dayCount or 1, (d.dayCount or 1) == 1 and "" or "s")
                        elseif d.isMergedBucket then
                            header = string.format("%s  (%d sales)", date("%m/%d %H:%M", d.t), d.dayCount or 1)
                        elseif d.tradeName then
                            header = string.format("%s x%d  (%s)", d.tradeName, d.tradeQty or 1, date("%m/%d %H:%M", d.t))
                        else
                            header = "Sale: " .. date("%Y-%m-%d %H:%M", d.t)
                        end
                        GameTooltip:AddLine(header, 1, 1, 1)
                        local c = d.value >= 0 and { 0.25, 0.90, 0.55 } or { 0.95, 0.35, 0.35 }
                        GameTooltip:AddDoubleLine("Cumulative ROI:", string.format("%+.1f%%", d.value), 0.75, 0.8, 0.88, c[1], c[2], c[3])
                        if d.cumProfit ~= nil then
                            local pc = d.cumProfit >= 0 and { 0.25, 0.90, 0.55 } or { 0.95, 0.35, 0.35 }
                            GameTooltip:AddDoubleLine("Cumulative Profit:", ns.FormatMoney(d.cumProfit, true), 0.75, 0.8, 0.88, pc[1], pc[2], pc[3])
                        end
                        if d.tradeProfit ~= nil then
                            local tc = d.tradeProfit >= 0 and { 0.25, 0.90, 0.55 } or { 0.95, 0.35, 0.35 }
                            local periodLbl = d.isDailyBucket and "Day Profit:" or (d.isMergedBucket and "Period Profit:" or "This Trade:")
                            GameTooltip:AddDoubleLine(periodLbl, ns.FormatMoney(d.tradeProfit, true), 0.75, 0.8, 0.88, tc[1], tc[2], tc[3])
                        end
                        if d.topSellers and #d.topSellers > 0 then
                            GameTooltip:AddLine(" ")
                            GameTooltip:AddLine("Top Sellers:", 1.0, 0.82, 0.0)
                            for _, s in ipairs(d.topSellers) do
                                local sc = (s.profit or 0) >= 0 and { 0.25, 0.90, 0.55 } or { 0.95, 0.35, 0.35 }
                                GameTooltip:AddDoubleLine(
                                    string.format("  %s x%d", s.name or "Item", s.qty or 0),
                                    ns.FormatMoney(s.profit or 0, true),
                                    0.85, 0.88, 0.92,
                                    sc[1], sc[2], sc[3]
                                )
                            end
                        end
                    end
                    GameTooltip:Show()
                    return
                end
                GameTooltip:AddLine("Scan: " .. date("%Y-%m-%d %H:%M", d.t), 1, 1, 1)
                GameTooltip:AddDoubleLine("Market:", ns.FormatMoney(d.value), 0.75, 0.8, 0.88, 1, 1, 1)
                local compareCost = d.secondaryVal or d.refPrice
                if compareCost and compareCost > 0 then
                    local baseCost = d.secondaryVal or d.purchaseBase or d.refPrice
                    local refLbl = d.secondaryLabel and (d.secondaryLabel .. ":") or (d.refLabel or "Break-Even:")
                    GameTooltip:AddDoubleLine(refLbl, ns.FormatMoney(compareCost), 1.0, 0.78, 0.35, 1, 1, 1)
                    if d.listingFee and d.listingFee > 0 then
                        GameTooltip:AddDoubleLine("Listing Fee:", ns.FormatMoney(-d.listingFee), 0.85, 0.65, 0.45, 1, 0.75, 0.55)
                    end
                    local ahCut = d.includeAHCut and math.floor(d.value * 0.05 + 0.5) or 0
                    if ahCut > 0 then
                        GameTooltip:AddDoubleLine("5% AH Cut:", ns.FormatMoney(-ahCut), 0.85, 0.65, 0.45, 1, 0.75, 0.55)
                    end
                    local totalCost = baseCost + (d.listingFee or 0)
                    local diff = d.value - totalCost - ahCut
                    local pct = totalCost > 0 and ((diff / totalCost) * 100) or 0
                    local color = diff >= 0 and { 0.25, 0.90, 0.55 } or { 0.95, 0.35, 0.35 }
                    local profitLbl = d.secondaryLabel and "Craft Margin:" or "Net Profit:"
                    GameTooltip:AddDoubleLine(
                        profitLbl,
                        string.format("%s (%+.1f%%)", ns.FormatMoney(diff, true), pct),
                        0.75, 0.8, 0.88,
                        color[1], color[2], color[3]
                    )
                end
                GameTooltip:Show()
            end)
            dot:SetScript("OnLeave", function(self)
                self.ring:Hide()
                local sz = self.baseSize or 4
                self.tex:SetSize(sz, sz)
                graph.crossV:Hide()
                graph.crossH:Hide()
                GameTooltip:Hide()
            end)

            graph.dots[index] = dot
        end
        return graph.dots[index]
    end

    function graph:Clear()
        for _, l in ipairs(self.lines) do l:Hide() end
        for _, l in ipairs(self.secondaryLines) do l:Hide() end
        for _, s in ipairs(self.areaSlices) do s:Hide() end
        for _, d in ipairs(self.dots) do d:Hide() end
        for _, s in ipairs(self.refLineSegments) do s:Hide() end
        for _, gl in ipairs(self.gridLines) do gl:Hide() end
        for _, vgl in ipairs(self.vGridLines) do vgl:Hide() end
        for _, yl in ipairs(self.yLabels) do yl:Hide() end
        for _, xl in ipairs(self.xLabels) do xl:Hide() end
        self.crossV:Hide()
        self.crossH:Hide()
        self.latestTag:Hide()
    end

    --- Renders a classic stock chart of { t = timestamp, value = copper } scan points.
    function graph:SetData(title, points, refPrice, meta)
        self:Clear()
        self.titleText:SetText(title or "")
        meta = meta or {}

        if not points or #points == 0 then
            self.emptyText:Show()
            return
        end
        self.emptyText:Hide()

        local width = self:GetWidth()
        local height = self:GetHeight()
        if width < 120 or height < 80 then
            return
        end

        local plotLeft = GRAPH_PADDING_LEFT
        local plotRight = width - GRAPH_PADDING_RIGHT
        local plotBottom = GRAPH_PADDING_BOTTOM
        local plotTop = height - GRAPH_PADDING_TOP
        local plotW = plotRight - plotLeft
        local plotH = plotTop - plotBottom

        local isPctMode = (meta.mode == "percent")
        local secPts = meta.secondaryPoints
        local hasSecCurve = (type(secPts) == "table" and #secPts >= 2)
        local hasRef = refPrice ~= nil and (refPrice > 0 or meta.allowZeroRef)
        if isPctMode then
            self.legendMarket:SetText("|cff3ddc84-- Cum. ROI|r   |cffffd100-- 0%|r   |cffffd100[·] Period|r   |cffcccccc· Trade|r")
        elseif meta.secondaryLabel and (hasSecCurve or hasRef) then
            self.legendMarket:SetText(string.format("|cff3ddc84-- Market|r   |cffffb84d-- %s|r   |cffcccccc· Scan|r", meta.secondaryLabel))
        elseif not hasRef then
            self.legendMarket:SetText("|cff4fd1c5-- Market|r   |cffcccccc· Scan|r")
        else
            self.legendMarket:SetText("|cff3ddc84-- Market|r   |cffffd100-- Break-Even|r   |cffcccccc· Scan|r")
        end

        -- Determine Y bounds (include refPrice & secondaryPoints so baselines and craft curves stay visible)
        local minY = math.huge
        local maxY = -math.huge
        for _, p in ipairs(points) do
            if p.value < minY then minY = p.value end
            if p.value > maxY then maxY = p.value end
        end
        if hasSecCurve then
            for _, sp in ipairs(secPts) do
                if sp.value < minY then minY = sp.value end
                if sp.value > maxY then maxY = sp.value end
            end
        end
        if hasRef then
            if refPrice < minY then minY = refPrice end
            if refPrice > maxY then maxY = refPrice end
        end

        if minY == maxY then
            local pad = isPctMode and 5 or math.max(100, math.floor(maxY * 0.15))
            minY = isPctMode and (minY - pad) or math.max(0, minY - pad)
            maxY = maxY + pad
        else
            local range = maxY - minY
            minY = isPctMode and (minY - range * 0.12) or math.max(0, minY - range * 0.12)
            maxY = maxY + range * 0.12
        end

        local ySpan = math.max(0.001, maxY - minY)

        -- Horizontal grid + Y labels
        for i = 1, 5 do
            local frac = (i - 1) / 4
            local yOff = plotBottom + frac * plotH
            local val = minY + frac * ySpan

            local gl = self.gridLines[i]
            gl:SetStartPoint("BOTTOMLEFT", plotLeft, yOff)
            gl:SetEndPoint("BOTTOMLEFT", plotRight, yOff)
            gl:Show()

            local yl = self.yLabels[i]
            yl:ClearAllPoints()
            yl:SetPoint("RIGHT", self, "BOTTOMLEFT", plotLeft - 6, yOff)
            yl:SetText(isPctMode and string.format("%+.1f%%", val) or ns.FormatMoneyShort(val))
            yl:Show()
        end

        -- Dashed break-even / 0% reference line (skipped when a full historical secondary curve is drawn)
        if hasRef and not hasSecCurve then
            local refFrac = (refPrice - minY) / ySpan
            local refY = plotBottom + refFrac * plotH
            local segCount = #self.refLineSegments
            local step = plotW / segCount
            for i = 1, segCount do
                local x1 = plotLeft + (i - 1) * step
                local x2 = math.min(plotRight, x1 + step * 0.52)
                local seg = self.refLineSegments[i]
                seg:SetStartPoint("BOTTOMLEFT", x1, refY)
                seg:SetEndPoint("BOTTOMLEFT", x2, refY)
                seg:Show()
            end
        end

        -- Compute screen coordinates for each point
        local coords = {}
        local n = #points
        local tMin = points[1].t
        local tMax = points[n].t
        local tSpan = math.max(1, tMax - tMin)

        for i, p in ipairs(points) do
            local xFrac
            if n == 1 then
                xFrac = 0.5
            elseif tMax == tMin then
                xFrac = (i - 1) / (n - 1)
            else
                xFrac = (p.t - tMin) / tSpan
            end
            local yFrac = (p.value - minY) / ySpan
            coords[i] = {
                x = plotLeft + xFrac * plotW,
                y = plotBottom + yFrac * plotH,
                t = p.t,
                value = p.value,
                raw = p,
            }
        end

        -- Stock line color: emerald green if latest >= refPrice, crimson red if below, teal if neutral
        local latestVal = points[n].value
        local r, g, b = 0.31, 0.82, 0.77
        if hasRef then
            if latestVal >= refPrice then
                r, g, b = 0.22, 0.86, 0.52
            else
                r, g, b = 0.94, 0.35, 0.35
            end
        end

        -- Draw subtle shaded area fill under the stock curve (interpolated across pooled slices)
        if n >= 2 then
            local xStart = coords[1].x
            local xEnd = coords[n].x
            local spanX = xEnd - xStart
            if spanX > 2 then
                local sliceW = spanX / AREA_SLICE_COUNT
                local segIdx = 1
                for s = 1, AREA_SLICE_COUNT do
                    local cx = xStart + (s - 0.5) * sliceW
                    while segIdx < (n - 1) and coords[segIdx + 1].x < cx do
                        segIdx = segIdx + 1
                    end
                    local c1, c2 = coords[segIdx], coords[segIdx + 1]
                    local dx = c2.x - c1.x
                    local cy = c1.y
                    if dx > 0.001 then
                        local frac = math.max(0, math.min(1, (cx - c1.x) / dx))
                        cy = c1.y + (c2.y - c1.y) * frac
                    end
                    local sliceH = math.max(1, cy - plotBottom)
                    local slice = self.areaSlices[s]
                    slice:ClearAllPoints()
                    slice:SetPoint("BOTTOMLEFT", self, "BOTTOMLEFT", xStart + (s - 1) * sliceW, plotBottom)
                    slice:SetSize(math.max(1, sliceW + 0.6), sliceH)
                    ApplyVerticalAreaFade(slice, r, g, b)
                    slice:Show()
                end
            end
        end

        -- Draw secondary historical curve (e.g. Watchlist Craft Cost) when 2+ snapshots exist
        if hasSecCurve then
            local secCoords = {}
            local sn = #secPts
            for i, sp in ipairs(secPts) do
                local sxFrac
                if tMax == tMin then
                    sxFrac = (i - 1) / math.max(1, sn - 1)
                else
                    sxFrac = math.max(0, math.min(1, (sp.t - tMin) / tSpan))
                end
                local syFrac = (sp.value - minY) / ySpan
                secCoords[i] = {
                    x = plotLeft + sxFrac * plotW,
                    y = plotBottom + syFrac * plotH,
                }
            end
            for i = 1, sn - 1 do
                local sline = AcquireSecondaryLine(i)
                sline:SetColorTexture(1.0, 0.72, 0.25, 0.90)
                sline:SetStartPoint("BOTTOMLEFT", secCoords[i].x, secCoords[i].y)
                sline:SetEndPoint("BOTTOMLEFT", secCoords[i + 1].x, secCoords[i + 1].y)
                sline:Show()
            end
        end

        -- Helper: look up secondary curve value at timestamp `ts` (nearest prior point)
        local function LookupSecondaryAt(ts)
            if not hasSecCurve then return nil end
            local val = secPts[1].value
            for i = 1, #secPts do
                if secPts[i].t <= ts then
                    val = secPts[i].value
                else
                    break
                end
            end
            return val
        end

        -- Draw crisp stock price line segments
        for i = 1, n - 1 do
            local line = AcquireLine(i)
            line:SetColorTexture(r, g, b, 0.95)
            line:SetStartPoint("BOTTOMLEFT", coords[i].x, coords[i].y)
            line:SetEndPoint("BOTTOMLEFT", coords[i + 1].x, coords[i + 1].y)
            line:Show()
        end

        -- Draw small 4x4 scan indicator pips (decimate if > 45 scans so chart stays clean)
        local step = math.max(1, math.floor(n / 42))
        local dotIdx = 0
        for i = 1, n do
            if i == 1 or i == n or (i % step == 0) then
                dotIdx = dotIdx + 1
                local dot = AcquireScanPip(dotIdx)
                dot:ClearAllPoints()
                dot:SetPoint("CENTER", self, "BOTTOMLEFT", coords[i].x, coords[i].y)
                local raw = coords[i].raw
                local isPeriodBucket = raw and (raw.isDailyBucket or raw.isMergedBucket)
                if isPeriodBucket then
                    dot.bucketBorder:Show()
                    dot.bucketBg:Show()
                else
                    dot.bucketBorder:Hide()
                    dot.bucketBg:Hide()
                end
                -- Highlight the most recent scan slightly brighter
                if i == n then
                    dot.tex:SetColorTexture(1, 1, 1, 1)
                    dot.baseSize = isPeriodBucket and 4 or 5
                    dot.tex:SetSize(dot.baseSize, dot.baseSize)
                else
                    dot.tex:SetColorTexture(r, g, b, 0.95)
                    dot.baseSize = 4
                    dot.tex:SetSize(4, 4)
                end
                dot.pointData = {
                    mode = meta.mode,
                    t = coords[i].t,
                    value = coords[i].value,
                    isBaseline = coords[i].raw and coords[i].raw.isBaseline,
                    cumProfit = coords[i].raw and coords[i].raw.cumProfit,
                    cumCost = coords[i].raw and coords[i].raw.cumCost,
                    tradeName = coords[i].raw and coords[i].raw.tradeName,
                    tradeQty = coords[i].raw and coords[i].raw.tradeQty,
                    tradeProfit = coords[i].raw and coords[i].raw.tradeProfit,
                    isDailyBucket = coords[i].raw and coords[i].raw.isDailyBucket,
                    isMergedBucket = coords[i].raw and coords[i].raw.isMergedBucket,
                    dayCount = coords[i].raw and coords[i].raw.dayCount,
                    topSellers = coords[i].raw and coords[i].raw.topSellers,
                    sx = coords[i].x,
                    sy = coords[i].y,
                    plotLeft = plotLeft,
                    plotRight = plotRight,
                    plotBottom = plotBottom,
                    plotTop = plotTop,
                    refPrice = refPrice,
                    refLabel = meta.refLabel,
                    secondaryVal = LookupSecondaryAt(coords[i].t),
                    secondaryLabel = meta.secondaryLabel,
                    purchaseBase = meta.purchaseBase,
                    listingFee = meta.listingFee,
                    includeAHCut = meta.includeAHCut,
                }
                dot:Show()
            end
        end

        -- Pin latest price / ROI badge on the right axis (classic stock chart callout)
        self.latestTag:ClearAllPoints()
        self.latestTag:SetPoint("LEFT", self, "BOTTOMLEFT", plotRight + 3, coords[n].y)
        self.latestTag:SetBackdropColor(r * 0.35, g * 0.35, b * 0.35, 0.95)
        self.latestTag:SetBackdropBorderColor(r, g, b, 0.95)
        self.latestTag.text:SetText(isPctMode and string.format("%+.1f%%", latestVal) or ns.FormatMoneyShort(latestVal))
        self.latestTag:Show()

        -- Calendar-aligned vertical grid lines + X-axis labels
        if n == 1 then
            local xl = self.xLabels[1]
            xl:ClearAllPoints()
            xl:SetPoint("TOP", self, "BOTTOMLEFT", coords[1].x, plotBottom - 6)
            xl:SetText(date("%m/%d %H:%M", points[1].t))
            xl:Show()
        else
            local ticks = BuildCalendarTicks(tMin, tMax, plotW)
            local drawn = 0
            local lastX = -1e9
            for _, tick in ipairs(ticks) do
                if drawn >= #self.vGridLines then break end
                local frac = (tick.t - tMin) / tSpan
                local xPos = plotLeft + frac * plotW
                if xPos >= plotLeft - 0.5 and xPos <= plotRight + 0.5 and (xPos - lastX) >= 44 then
                    drawn = drawn + 1
                    lastX = xPos

                    local vgl = self.vGridLines[drawn]
                    vgl:SetStartPoint("BOTTOMLEFT", xPos, plotBottom)
                    vgl:SetEndPoint("BOTTOMLEFT", xPos, plotTop)
                    vgl:Show()

                    local xl = self.xLabels[drawn]
                    xl:ClearAllPoints()
                    xl:SetPoint("TOP", self, "BOTTOMLEFT", xPos, plotBottom - 6)
                    xl:SetText(tick.label)
                    xl:Show()
                end
            end
        end
    end

    return graph
end

ns._BuildCalendarTicks = BuildCalendarTicks
