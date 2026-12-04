#tag Module
Protected Module MacCursor
	#tag Method, Flags = &h0
		Sub Hide()
		  Declare Function CGMainDisplayID Lib "CoreGraphics" () As UInt32
		  Declare Function CGDisplayHideCursor Lib "CoreGraphics" (display As UInt32) As Integer
		  Var display As UInt32 = CGMainDisplayID
		  Call CGDisplayHideCursor(display)
		  
		  
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub Show()
		  Declare Function CGMainDisplayID Lib "CoreGraphics" () As UInt32
		  Declare Function CGDisplayShowCursor Lib "CoreGraphics" (display As UInt32) As Integer
		  Var display As UInt32 = CGMainDisplayID
		  Call CGDisplayShowCursor(display)
		  
		  
		End Sub
	#tag EndMethod


	#tag ViewBehavior
		#tag ViewProperty
			Name="Name"
			Visible=true
			Group="ID"
			InitialValue=""
			Type="String"
			EditorType=""
		#tag EndViewProperty
		#tag ViewProperty
			Name="Index"
			Visible=true
			Group="ID"
			InitialValue="-2147483648"
			Type="Integer"
			EditorType=""
		#tag EndViewProperty
		#tag ViewProperty
			Name="Super"
			Visible=true
			Group="ID"
			InitialValue=""
			Type="String"
			EditorType=""
		#tag EndViewProperty
		#tag ViewProperty
			Name="Left"
			Visible=true
			Group="Position"
			InitialValue="0"
			Type="Integer"
			EditorType=""
		#tag EndViewProperty
		#tag ViewProperty
			Name="Top"
			Visible=true
			Group="Position"
			InitialValue="0"
			Type="Integer"
			EditorType=""
		#tag EndViewProperty
	#tag EndViewBehavior
End Module
#tag EndModule
