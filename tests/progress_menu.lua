-- Minimal KOReader widgets. Exercise the actual tap handlers in both suites.
local widget={new=function(_,t)
    function t:getSize()
        return {w=math.min(t.max_width or 900, t.text and #t.text*5 or 900),h=100}
    end
    return t
end}
for _,name in ipairs({"textwidget","verticalgroup","verticalspan","horizontalspan","horizontalgroup",
                       "container/inputcontainer","container/framecontainer"}) do
    package.loaded["ui/widget/"..name]=widget
end
package.loaded["ui/gesturerange"]=widget
package.loaded["ui/font"]={getFace=function(_,f) return f end}
package.loaded["ui/size"]={padding={large=10,default=5},border={default=1},radius={button=5}}
package.loaded["ui/widget/buttondialog"]={new=function(_,t)
    function t:getAddedWidgetAvailableWidth() return 900 end
    function t:addWidget(body)
        self.body,self.labels,self.cards=body,{},{}
        local function visit(w)
            if w.onTapPosition then
                local tap=w.ges_events.TapPosition[1]
                assert(tap.ges=="tap" and tap.range==w.dimen and w.dimen.w==900)
                self.cards[#self.cards+1]=w
            end
            if w.text then
                assert(w.max_width>0 and w.max_width<=900 and not w.text:find("\n"))
                self.labels[#self.labels+1]=w
            end
            for _,child in ipairs(w) do visit(child) end
        end
        visit(body)
    end
    function t:action(i)
        if i==#self.cards+1 then return self.buttons[1][1].callback end
        local card=assert(self.cards[i])
        return function() assert(card:onTapPosition()) end
    end
    return t
end}
