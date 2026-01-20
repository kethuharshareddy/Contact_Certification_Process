trigger ContactTrigger on Contact (After update) {

    If(Trigger.isAfter && Trigger.isUpdate){
       ContactTriggerHelper.filesTobeDeletedFromDropbox(Trigger.New, Trigger.oldMap, Trigger.isAfter, Trigger.isUpdate);
         
    }
    
}