local _, ns = ...

--------------------------------------------------------------------------------
-- Lightweight Native Line Graph Widget (Zero External Libraries)
-- Draws market value history against a Purchase Price / Cost Basis baseline.
--------------------------------------------------------------------------------

local GRAPH_PADDING_LEFT = 62
local GRAPH_PADDING_RIGHT = 18
local GRAPH_PADDING_TOP = 24
local GRAPH_PADDING_BOTTOM = 28

function ns.CreateGraphWidget(parent)
    local graph = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    graph:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\Buttons\\WHITE8x8",
        edgeSize = 1,
    })
    graph:SetBackdropColor(0.07, 0.08, 0.11, 0.95)
    graph:SetBackdropBorderColor(0.22, 0.25, 0.32, 1)

    graph.lines = {}
    graph.gridLines = {}
    graph.yLabels = {}
    graph.xLabels = {}
    graph.dots = {}
    graph.refLineSegments = {}

    -- Empty state text
    graph.emptyText = graph:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    graph.emptyText:SetPoint("CENTER", graph, "CENTER", 0, 0)
    graph.emptyText:SetTextColor(0.6, 0.65, 0.72)
    graph.emptyText:SetText("No price history yet.\nRun an Auctionator full scan or add an investment.")

    -- Legend (top-right)
    graph.legendMarket = graph:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    graph.legendMarket:SetPoint("TOPRIGHT", graph, "TOPRIGHT", -14, -7)
    graph.legendMarket:SetText("|cff4fd1c5-- Market Value|r   |cffffb84d-- Purchase Price|r")

    -- Title (top-left)
    graph.titleText = graph:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    graph.titleText:SetPoint("TOPLEFT", graph, "TOPLEFT", 12, -7)
    graph.titleText:SetTextColor(0.85, 0.88, 0.94)

    -- Create 5 horizontal grid lines + Y-axis labels
    for i = 1, 5 do
        local gl = graph:CreateLine(nil, "BACKGROUND")
        gl:SetThickness(1)
        gl:SetColorTexture(0.18, 0.21, 0.27, 0.6)
        graph.gridLines[i] = gl

        local lbl = graph:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        lbl:SetJustifyH("RIGHT")
        lbl:SetTextColor(0.62, 0.67, 0.75)
        graph.yLabels[i] = lbl
    end

    -- Create 4 X-axis date labels
    for i = 1, 4 do
        local lbl = graph:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        lbl:SetJustifyH("CENTER")
        lbl:SetTextColor(0.62, 0.67, 0.75)
        graph.xLabels[i] = lbl
    end

    -- Dashed reference line (Purchase Price / Cost Basis)
    for i = 1, 24 do
        local seg = graph:CreateLine(nil, "ARTWORK")
        seg:SetThickness(1.5)
        seg:SetColorTexture(1.0, 0.72, 0.30, 0.85)
        seg:Hide()
        graph.refLineSegments[i] = seg
    end

    local function AcquireLine(index)
        if not graph.lines[index] then
            local line = graph:CreateLine(nil, "OVERLAY")
            line:SetThickness(2.2)
            graph.lines[index] = line
        end
        return graph.lines[index]
    end

    local function AcquireDot(index)
        if not graph.dots[index] then
            local dot = CreateFrame("Button", nil, graph)
            dot:SetSize(8, 8)
            local tex = dot:CreateTexture(nil, "OVERLAY")
            tex:SetAllPoints()
            tex:SetColorTexture(1, 1, 1, 1)
            dot.tex = tex

            dot:SetScript("OnEnter", function(self)
                if not self.pointData then
                    return
                end
                GameTooltip:SetOwner(self, "ANCHOR_TOP")
                GameTooltip:ClearLines()
                local d = self.pointData
                GameTooltip:AddLine(date("%Y-%m-%d %H:%M", d.t), 1, 1, 1)
                GameTooltip:AddDoubleLine("Market:", ns.FormatMoney(d.value), 0.75, 0.8, 0.88, 1, 1, 1)
                if d.refPrice and d.refPrice > 0 then
                    local baseCost = d.purchaseBase or d.refPrice
                    GameTooltip:AddDoubleLine(d.refLabel or "Break-Even:", ns.FormatMoney(d.refPrice), 1.0, 0.78, 0.35, 1, 1, 1)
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
                    GameTooltip:AddDoubleLine(
                        "Net Profit:",
                        string.format("%s (%.1f%%)", ns.FormatMoney(diff, true), pct),
                        0.75, 0.8, 0.88,
                        color[1], color[2], color[3]
                    )
                end
                GameTooltip:Show()
            end)
            dot:SetScript("OnLeave", function()
                GameTooltip:Hide()
            end)

            graph.dots[index] = dot
        end
        return graph.dots[index]
    end

    function graph:Clear()
        for _, l in ipairs(self.lines) do l:Hide() end
        for _, d in ipairs(self.dots) do d:Hide() end
        for _, s in ipairs(self.refLineSegments) do s:Hide() end
        for _, gl in ipairs(self.gridLines) do gl:Hide() end
        for _, yl in ipairs(self.yLabels) do yl:Hide() end
        for _, xl in ipairs(self.xLabels) do xl:Hide() end
    end

    --- Renders a series of { t = timestamp, value = copper } points with an optional reference price line and fee metadata.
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
        if width < 100 or height < 80 then
            return
        end

        local plotW = width - GRAPH_PADDING_LEFT - GRAPH_PADDING_RIGHT
        local plotH = height - GRAPH_PADDING_TOP - GRAPH_PADDING_BOTTOM

        -- Determine Y bounds (include refPrice so purchase line is always visible)
        local minY = math.huge
        local maxY = -math.huge
        for _, p in ipairs(points) do
            if p.value < minY then minY = p.value end
            if p.value > maxY then maxY = p.value end
        end
        if refPrice and refPrice > 0 then
            if refPrice < minY then minY = refPrice end
            if refPrice > maxY then maxY = refPrice end
        end

        if minY == maxY then
            local pad = math.max(100, math.floor(maxY * 0.15))
            minY = math.max(0, minY - pad)
            maxY = maxY + pad
        else
            local range = maxY - minY
            minY = math.max(0, minY - range * 0.12)
            maxY = maxY + range * 0.12
        end

        local ySpan = math.max(1, maxY - minY)

        -- Draw horizontal grid + Y labels
        for i = 1, 5 do
            local frac = (i - 1) / 4
            local yOff = GRAPH_PADDING_BOTTOM + frac * plotH
            local val = minY + frac * ySpan

            local gl = self.gridLines[i]
            gl:SetStartPoint("BOTTOMLEFT", GRAPH_PADDING_LEFT, yOff)
            gl:SetEndPoint("BOTTOMLEFT", GRAPH_PADDING_LEFT + plotW, yOff)
            gl:Show()

            local yl = self.yLabels[i]
            yl:ClearAllPoints()
            yl:SetPoint("RIGHT", self, "BOTTOMLEFT", GRAPH_PADDING_LEFT - 6, yOff)
            yl:SetText(ns.FormatMoneyShort(val))
            yl:Show()
        end

        -- Draw dashed Purchase Price reference line
        if refPrice and refPrice > 0 then
            local refFrac = (refPrice - minY) / ySpan
            local refY = GRAPH_PADDING_BOTTOM + refFrac * plotH
            local segCount = #self.refLineSegments
            local step = plotW / segCount
            for i = 1, segCount do
                local x1 = GRAPH_PADDING_LEFT + (i - 1) * step
                local x2 = math.min(GRAPH_PADDING_LEFT + plotW, x1 + step * 0.55)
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
                x = GRAPH_PADDING_LEFT + xFrac * plotW,
                y = GRAPH_PADDING_BOTTOM + yFrac * plotH,
                t = p.t,
                value = p.value,
            }
        end

        -- Line color: green if latest >= refPrice, red if below, teal if no refPrice
        local latestVal = points[n].value
        local r, g, b = 0.31, 0.82, 0.77 -- teal
        if refPrice and refPrice > 0 then
            if latestVal >= refPrice then
                r, g, b = 0.24, 0.86, 0.52 -- green
            else
                r, g, b = 0.94, 0.36, 0.36 -- red
            end
        end

        -- Draw connecting segments
        for i = 1, n - 1 do
            local line = AcquireLine(i)
            line:SetColorTexture(r, g, b, 0.95)
            line:SetStartPoint("BOTTOMLEFT", coords[i].x, coords[i].y)
            line:SetEndPoint("BOTTOMLEFT", coords[i + 1].x, coords[i + 1].y)
            line:Show()
        end

        -- Draw interactive dots (decimate if > 40 points so it stays crisp)
        local step = math.max(1, math.floor(n / 35))
        local dotIdx = 0
        for i = 1, n do
            if i == 1 or i == n or (i % step == 0) then
                dotIdx = dotIdx + 1
                local dot = AcquireDot(dotIdx)
                dot:ClearAllPoints()
                dot:SetPoint("CENTER", self, "BOTTOMLEFT", coords[i].x, coords[i].y)
                dot.tex:SetColorTexture(r, g, b, 1)
                dot.pointData = {
                    t = coords[i].t,
                    value = coords[i].value,
                    refPrice = refPrice,
                    refLabel = meta.refLabel,
                    purchaseBase = meta.purchaseBase,
                    listingFee = meta.listingFee,
                    includeAHCut = meta.includeAHCut,
                }
                dot:Show()
            end
        end

        -- Draw X-axis date labels
        if n == 1 then
            local xl = self.xLabels[1]
            xl:ClearAllPoints()
            xl:SetPoint("TOP", self, "BOTTOMLEFT", coords[1].x, GRAPH_PADDING_BOTTOM - 6)
            xl:SetText(date("%m/%d %H:%M", points[1].t))
            xl:Show()
        else
            local labelCount = math.min(4, n)
            for i = 1, labelCount do
                local frac = (i - 1) / (labelCount - 1)
                local ts = tMin + frac * tSpan
                local xPos = GRAPH_PADDING_LEFT + frac * plotW
                local xl = self.xLabels[i]
                xl:ClearAllPoints()
                xl:SetPoint("TOP", self, "BOTTOMLEFT", xPos, GRAPH_PADDING_BOTTOM - 6)
                xl:SetText(date("%m/%d", ts))
                xl:Show()
            end
        end
    end

    return graph
end
