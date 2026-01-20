trigger LeadTrigger on Lead (After insert, After update) {

    IF(Trigger.isAfter){
    //LeadTriggerHelper.HttpcalloutForZipCode(Trigger.new, Trigger.oldMap, Trigger.isInsert, Trigger.isUpdate);
    
        LeadTriggerHelper.autoLeadConversion(Trigger.new, Trigger.oldMap,Trigger.isInsert, Trigger.isUpdate);

        }
    

}